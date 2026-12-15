import Foundation

public struct SyncStatus: Sendable {
    public fileprivate(set) var peerCount = 0
    public fileprivate(set) var sharedKinds = Set<String>()
    public fileprivate(set) var conflicts = [SyncConflict]()
    public fileprivate(set) var sent = 0
    public fileprivate(set) var received = 0
    public fileprivate(set) var lastChange: Date?
    public fileprivate(set) var problem: String?
    public init() {}
}

/// Runs outside the UI actor. Each authenticated connection starts with
/// a category offer. No record bytes flow until both sides have opted in.
public final class SyncSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.daymark.replication", qos: .utility)
    private var tick: DispatchSourceTimer?
    private let replica: SyncReplica
    private let kinds: Set<String>
    private var peers = [UUID: Set<String>]()
    private var pending = [UUID: Date]()
    private var ready = Set<UUID>()
    private var status = SyncStatus()
    private var conflictWriterVersion: Int64?
    private let update: @Sendable (SyncStatus) -> Void
    private final class Receiver: @unchecked Sendable {
        weak var session: SyncSession?
        func enqueue(_ event: SyncTransportEvent) {
            session?.queue.async { [weak self] in self?.session?.handle(event) }
        }
    }
    let transport: SyncTransport

    public convenience init(databaseURL: URL, deviceID: UUID, kinds: Set<String>,
                            validate: @escaping @Sendable (String, UUID, Data) throws -> Void,
                            update: @escaping @Sendable (SyncStatus) -> Void) throws {
        try self.init(databaseURL: databaseURL, deviceID: deviceID, kinds: kinds,
                      loopbackOnly: false, validate: validate, update: update)
    }

    init(databaseURL: URL, deviceID: UUID, kinds: Set<String>, loopbackOnly: Bool,
         validate: @escaping @Sendable (String, UUID, Data) throws -> Void,
         update: @escaping @Sendable (SyncStatus) -> Void) throws {
        guard !kinds.isEmpty else { throw SyncReplicaError.scope }
        self.kinds = kinds
        self.update = update
        self.replica = try SyncReplica(databaseURL: databaseURL, deviceID: deviceID, kinds: kinds, validate: validate)
        let receiver = Receiver()
        transport = SyncTransport(deviceID: deviceID, loopbackOnly: loopbackOnly) { receiver.enqueue($0) }
        receiver.session = self
    }

    public func start(_ invite: SyncInvitation) throws {
        try queue.sync {
            guard tick == nil else { throw SyncTransportError.busy }
            status = SyncStatus()
            conflictWriterVersion = try replica.writerVersion()
            status.conflicts = try replica.conflicts()
            try transport.start(invite)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                guard let self, self.tick != nil else { return }
                do { try self.refreshLocalConflicts() } catch { self.report(error) }
                for id in self.ready {
                    guard self.pending[id].map({ Date().timeIntervalSince($0) < 5 }) != true else { continue }
                    do { try self.pump(id) } catch { self.report(error) }
                }
            }
            tick = timer
            timer.resume()
            publish()
        }
    }

    public func stop() {
        queue.sync {
            tick?.cancel()
            tick = nil
            transport.stop()
            for id in peers.keys { replica.disconnected(id) }
            ready.removeAll()
            pending.removeAll()
            peers.removeAll()
        }
    }

    deinit { tick?.cancel(); transport.stop() }

    public func resolve(_ conflict: SyncConflict, useAlternate: Bool) {
        queue.async { [weak self] in
            guard let self, self.tick != nil else { return }
            do {
                try self.replica.resolve(conflict, useAlternate: useAlternate)
                self.status.conflicts = try self.replica.conflicts()
                self.status.lastChange = Date()
                self.status.problem = nil
                self.publish()
            } catch {
                self.status.conflicts = (try? self.replica.conflicts()) ?? self.status.conflicts
                self.report(error, force: true)
            }
        }
    }

    /// Keep the review current even when no other device is connected. Capture
    /// the version before reading so a concurrent save causes another refresh.
    private func refreshLocalConflicts() throws {
        guard !status.conflicts.isEmpty else { return }
        let version = try replica.writerVersion()
        guard version != conflictWriterVersion else { return }
        let latest = try replica.conflicts()
        conflictWriterVersion = version
        guard latest.map(\.id) != status.conflicts.map(\.id) else { return }
        status.conflicts = latest
        publish()
    }

    private func pump(_ peer: UUID) throws {
        guard let scope = peers[peer], !scope.isEmpty else { return }
        if let frame = try replica.nextFrame(for: peer, kinds: scope) {
            try transport.send(Data([2]) + frame, to: peer)
            pending[peer] = Date()
        } else {
            pending[peer] = nil
        }
    }

    private func handle(_ event: SyncTransportEvent) {
        guard tick != nil else { return }
        do {
            switch event {
            case .connected(let peer):
                peers[peer] = []
                ready.remove(peer)
                pending[peer] = nil
                replica.disconnected(peer)
                let offer = try JSONEncoder().encode(kinds.sorted())
                try transport.send(Data([1]) + offer, to: peer)
            case .disconnected(let peer):
                replica.disconnected(peer)
                ready.remove(peer)
                pending[peer] = nil
                peers[peer] = nil
                publish()
            case .received(let payload, let peer):
                guard let permitted = peers[peer] else { return }
                switch payload.first {
                case 1:
                    guard !ready.contains(peer), payload.count <= 512,
                          let request = try? JSONDecoder().decode([String].self, from: payload.dropFirst()),
                          request.count <= 32 else { throw SyncReplicaError.scope }
                    peers[peer] = kinds.intersection(request)
                    ready.insert(peer)
                    status.problem = nil
                    publish()
                    try pump(peer)
                case 2:
                    guard ready.contains(peer), !permitted.isEmpty else { throw SyncReplicaError.scope }
                    let receipt = try replica.receive(Data(payload.dropFirst()), from: peer, kinds: permitted)
                    if let bytes = receipt.acknowledgment {
                        // The commit survives even if the connection fails during the ACK.
                        // A peer retry will be a no-op, so publish the change now.
                        if receipt.changedRecords > 0 {
                            status.received += receipt.changedRecords
                            status.conflicts = try replica.conflicts()
                            status.lastChange = Date()
                            status.problem = nil
                            publish()
                        }
                        try transport.send(Data([2]) + bytes, to: peer)
                    } else if pending.removeValue(forKey: peer) != nil {
                        status.sent += receipt.acknowledgedRecords
                        status.lastChange = Date()
                        status.problem = nil
                        publish()
                        try pump(peer)
                    }
                default: throw SyncReplicaError.invalid
                }
            case .unavailable: report(SyncTransportError.unavailable)
            }
        } catch { report(error) }
    }

    private func publish() {
        status.peerCount = ready.count
        status.sharedKinds = peers.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        update(status)
    }

    private func report(_ error: Error, force: Bool = false) {
        let message: String
        if let issue = error as? SyncTransportError { message = issue.localizedDescription }
        else if let issue = error as? SyncReplicaError { message = issue.localizedDescription }
        else { message = "A record failed validation. Check both devices for updates." }
        guard force || status.problem != message else { return }
        status.problem = message
        publish()
    }
}
