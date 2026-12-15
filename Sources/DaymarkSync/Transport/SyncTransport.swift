import Foundation
import Network

public enum SyncTransportEvent: Sendable {
    case connected(UUID)
    case disconnected(UUID)
    case received(Data, from: UUID)
    case unavailable
}

/// One local mesh participant. The owner supplies a stable replica ID and must
/// retain this object. All mutable network state and callbacks run on the same
/// serial queue. Keep the event handler short and dispatch UI work to MainActor.
/// A send confirms local enqueueing only. Replication owns delivery receipts.
public final class SyncTransport: @unchecked Sendable {
    public static let maximumPayloadBytes = SyncFrame.maximumPayload
    public static let serviceType = "_daymark-sync._tcp"

    private static let maxPeers = 16
    private static let maxPending = 12
    private static let maxQueuedBytes = 8 * 1_048_576
    private static let maxQueuedPerPeer = 2 * (SyncFrame.maximumBody + 4)

    private final class Link: @unchecked Sendable {
        let socket: NWConnection
        let channel: SyncChannel
        let dialing: SyncAlias?
        var peer: UUID?
        var ready = false
        var queuedBytes = 0
        var queuedPackets = 0
        let opened = SyncTransport.now
        var lastRead = SyncTransport.now
        var lastWrite = SyncTransport.now

        init(_ socket: NWConnection, channel: SyncChannel, dialing: SyncAlias?) {
            self.socket = socket
            self.channel = channel
            self.dialing = dialing
        }

        func hasRoom(for size: Int) -> Bool {
            queuedPackets < 64 && queuedBytes + size <= SyncTransport.maxQueuedPerPeer
        }
    }

    private static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
    private let queue = DispatchQueue(label: "Daymark.Sync.Transport", qos: .utility)
    private let onQueue = DispatchSpecificKey<UInt8>()
    private let event: @Sendable (SyncTransportEvent) -> Void
    private let deviceID: UUID
    private let loopbackOnly: Bool
    private var generation = UUID()
    private var invitation: SyncInvitation?
    private var alias: SyncAlias?
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var clock: DispatchSourceTimer?
    private var endpoints: [SyncAlias: NWEndpoint] = [:]
    private var links: [ObjectIdentifier: Link] = [:]
    private var peers: [UUID: Link] = [:]
    private var retry: [SyncAlias: (after: Double, delay: Double)] = [:]
    private var restartAfter: Double?
    private var globalBytes = 0
    private var unavailable = false

    public convenience init(deviceID: UUID, onEvent: @escaping @Sendable (SyncTransportEvent) -> Void) {
        self.init(deviceID: deviceID, loopbackOnly: false, onEvent: onEvent)
    }

    /// Internal loopback mode never advertises, browses or connects off-device.
    init(deviceID: UUID, loopbackOnly: Bool, onEvent: @escaping @Sendable (SyncTransportEvent) -> Void) {
        self.deviceID = deviceID
        self.loopbackOnly = loopbackOnly
        event = onEvent
        queue.setSpecific(key: onQueue, value: 1)
    }

    deinit { stop() }

    private func isolated<T>(_ action: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: onQueue) != nil { return try action() }
        return try queue.sync(execute: action)
    }

    private func emit(_ value: SyncTransportEvent) {
        let epoch = generation
        queue.async { [weak self] in
            guard let self, self.generation == epoch else { return }
            self.event(value)
        }
    }

    /// Starting again first closes all previous links and cancels queued events.
    /// Replacing the invitation establishes a new group with fresh traffic keys.
    public func start(_ invitation: SyncInvitation) throws {
        try isolated {
            reset()
            self.invitation = invitation
            alias = SyncAlias(invitation: invitation)
            do { try listen() }
            catch { reset(); throw SyncTransportError.unavailable }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(150))
            timer.setEventHandler { [weak self] in self?.tick() }
            clock = timer
            timer.resume()
        }
    }

    /// Stops network access and silences all old callbacks. The owner clears
    /// any displayed peer list when stopping explicitly or switching groups.
    public func stop() { isolated { reset() } }

    private func reset() {
        generation = UUID()
        clock?.cancel()
        clock = nil
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        for link in links.values { link.socket.cancel() }
        links.removeAll()
        peers.removeAll()
        endpoints.removeAll()
        retry.removeAll()
        globalBytes = 0
        restartAfter = nil
        unavailable = false
        invitation = nil
        alias = nil
    }

    /// Nil broadcasts to the current authenticated peer set. Reject before
    /// advancing any nonce if one of the selected queues lacks capacity.
    public func send(_ data: Data, to peer: UUID? = nil) throws {
        guard (1...Self.maximumPayloadBytes).contains(data.count) else { throw SyncTransportError.invalidPayload }
        try isolated {
            let targets: [Link]
            if let peer { targets = peers[peer].map { [$0] } ?? [] }
            else { targets = Array(peers.values) }
            guard !targets.isEmpty else { throw SyncTransportError.notConnected }
            let size = data.count + 1 + 12 + 16 + 4
            guard globalBytes + size * targets.count <= Self.maxQueuedBytes,
                  targets.allSatisfy({ $0.hasRoom(for: size) }) else { throw SyncTransportError.busy }
            for target in targets {
                do { try write(target.channel.send(data), on: target) }
                catch { close(target); throw SyncTransportError.notConnected }
            }
        }
    }

    private func networkParameters(listening: Bool = false) -> NWParameters {
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        options.connectionTimeout = 10
        let parameters = NWParameters(tls: nil, tcp: options)
        if loopbackOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        } else {
            parameters.includePeerToPeer = true
            parameters.prohibitedInterfaceTypes = [.cellular]
        }
        #if targetEnvironment(simulator) && DEBUG
        // The simulator may not classify another simulator as a local route.
        // Tests are already bound exclusively to 127.0.0.1 on both ends.
        if listening && !loopbackOnly { parameters.acceptLocalOnly = true }
        #else
        if listening { parameters.acceptLocalOnly = true }
        #endif
        return parameters
    }

    private func listen() throws {
        guard let alias else { throw SyncTransportError.unavailable }
        let service = try NWListener(using: networkParameters(listening: true))
        listener = service
        if !loopbackOnly {
            var advertisement = NWListener.Service(name: alias.name, type: Self.serviceType, domain: "local.")
            advertisement.noAutoRename = true
            service.service = advertisement
        }
        service.newConnectionHandler = { [weak self, weak service] socket in
            guard let self, let service, self.listener === service else { socket.cancel(); return }
            self.attach(socket, dialing: nil)
        }
        service.stateUpdateHandler = { [weak self, weak service] state in
            guard let self, let service, self.listener === service else { return }
            switch state {
            case .waiting: self.reportUnavailable()
            case .failed: self.restartDiscovery()
            case .ready: self.unavailable = false
            default: break
            }
        }
        service.start(queue: queue)
        guard !loopbackOnly else { return }
        let discovery = NWBrowser(for: .bonjour(type: Self.serviceType, domain: "local."),
                                  using: networkParameters())
        browser = discovery
        discovery.stateUpdateHandler = { [weak self, weak discovery] state in
            guard let self, let discovery, self.browser === discovery else { return }
            switch state {
            case .waiting: self.reportUnavailable()
            case .failed: self.restartDiscovery()
            case .ready: self.unavailable = false
            default: break
            }
        }
        discovery.browseResultsChangedHandler = { [weak self, weak discovery] results, _ in
            guard let self, let discovery, self.browser === discovery else { return }
            let entries = results.compactMap { result -> (String, NWEndpoint)? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                return (name, result.endpoint)
            }
            self.update(entries)
        }
        discovery.start(queue: queue)
    }

    private func reportUnavailable() {
        if !unavailable { emit(.unavailable) }
        unavailable = true
    }

    private func restartDiscovery() {
        reportUnavailable()
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
        endpoints.removeAll()
        retry.removeAll()
        restartAfter = Self.now + 5
    }

    private func update(_ services: [(String, NWEndpoint)]) {
        guard let invitation, let alias else { return }
        var found: [SyncAlias: NWEndpoint] = [:]
        for (name, endpoint) in services {
            guard let other = SyncAlias(name: name, invitation: invitation), alias.dials(other) else { continue }
            found[other] = endpoint
            if found.count >= Self.maxPeers * 2 { break }
        }
        endpoints = found
        retry = retry.filter { found[$0.key] != nil }
        reconcile()
    }

    private func reconcile() {
        let now = Self.now
        let busy = Set(links.values.compactMap { $0.dialing })
        for (other, address) in endpoints where !busy.contains(other) {
            if peers.count >= Self.maxPeers || links.count - peers.count >= Self.maxPending { return }
            if let next = retry[other], next.after > now { continue }
            attach(NWConnection(to: address, using: networkParameters()), dialing: other)
        }
    }

    private func attach(_ socket: NWConnection, dialing: SyncAlias?) {
        guard let invitation, let alias, peers.count < Self.maxPeers,
              links.count - peers.count < Self.maxPending else { socket.cancel(); return }
        let channel = SyncChannel(invitation: invitation, local: alias, deviceID: deviceID, dialing: dialing)
        let link = Link(socket, channel: channel, dialing: dialing)
        links[ObjectIdentifier(link)] = link
        socket.stateUpdateHandler = { [weak self, weak link] state in
            guard let self, let link, self.owns(link) else { return }
            switch state {
            case .ready:
                guard !link.ready else { return }
                link.ready = true
                do {
                    if link.dialing != nil { try self.write(link.channel.opening(), on: link) }
                    self.readPrefix(on: link)
                } catch { self.close(link) }
            case .failed, .cancelled, .waiting:
                self.close(link)
            default: break
            }
        }
        socket.start(queue: queue)
    }

    private func owns(_ link: Link) -> Bool { links[ObjectIdentifier(link)] === link }

    private func close(_ link: Link) {
        guard links.removeValue(forKey: ObjectIdentifier(link)) != nil else { return }
        globalBytes -= link.queuedBytes
        link.socket.cancel()
        if let peer = link.peer, peers[peer] === link {
            peers.removeValue(forKey: peer)
            emit(.disconnected(peer))
        }
        if let address = link.dialing, endpoints[address] != nil {
            let delay = min((retry[address]?.delay ?? 0.5) * 2, 30)
            retry[address] = (Self.now + delay, delay)
        }
    }

    private func write(_ body: Data, on link: Link) throws {
        let packet = try SyncFrame.packet(body)
        let size = packet.count
        guard globalBytes + size <= Self.maxQueuedBytes, link.hasRoom(for: size)
        else { throw SyncTransportError.busy }
        link.queuedBytes += size
        globalBytes += size
        link.queuedPackets += 1
        link.lastWrite = Self.now
        link.socket.send(content: packet, completion: .contentProcessed { [weak self, weak link] error in
            guard let self, let link, self.owns(link) else { return }
            link.queuedBytes -= size
            self.globalBytes -= size
            link.queuedPackets -= 1
            if error != nil { self.close(link) }
        })
    }

    private func readPrefix(on link: Link) {
        link.socket.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self, weak link] data, _, end, error in
            guard let self, let link, self.owns(link) else { return }
            guard let data, !end, error == nil,
                  let size = try? SyncFrame.length(data, limit: link.channel.receiveLimit)
            else { self.close(link); return }
            self.readBody(size, on: link)
        }
    }

    private func readBody(_ count: Int, on link: Link) {
        link.socket.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self, weak link] data, _, end, error in
            guard let self, let link, self.owns(link) else { return }
            guard let data, data.count == count, error == nil else { self.close(link); return }
            do {
                let next = try link.channel.receive(data)
                link.lastRead = Self.now
                if let peer = next.connected {
                    guard self.peers.count < Self.maxPeers, self.peers[peer] == nil else {
                        self.close(link)
                        return
                    }
                }
                if let reply = next.reply { try self.write(reply, on: link) }
                if let peer = next.connected {
                    link.peer = peer
                    self.peers[peer] = link
                    if let alias = link.dialing { self.retry.removeValue(forKey: alias) }
                    self.emit(.connected(peer))
                }
                if let payload = next.payload {
                    guard let peer = link.peer else { throw SyncWireFault.invalidFrame }
                    self.emit(.received(payload, from: peer))
                }
                if end { self.close(link) }
                else { self.readPrefix(on: link) }
            } catch { self.close(link) }
        }
    }

    private func tick() {
        let now = Self.now
        if let restartAfter, now >= restartAfter {
            self.restartAfter = nil
            do { try listen() } catch { restartDiscovery() }
        }
        for link in Array(links.values) {
            guard link.peer != nil else {
                if now - link.opened > 15 { close(link) }
                continue
            }
            if now - link.lastRead > 60 { close(link); continue }
            if now - link.lastWrite > 15, link.hasRoom(for: 64) {
                do { try write(link.channel.heartbeat(), on: link) }
                catch { close(link) }
            }
        }
        reconcile()
    }

    // Tests exercise the real TCP path through 127.0.0.1 and synthetic
    // discovery. These hooks are inert for all Bonjour participants.
    var loopbackRecord: (String, NWEndpoint.Port)? {
        isolated {
            guard loopbackOnly, let alias, let listener, listener.state == .ready,
                  let port = listener.port, port != .any else { return nil }
            return (alias.name, port)
        }
    }

    func discoverLoopback(_ records: [(String, NWEndpoint.Port)]) {
        isolated {
            guard loopbackOnly else { return }
            update(records.map { ($0.0, .hostPort(host: .ipv4(.loopback), port: $0.1)) })
        }
    }

    func interruptLoopback(_ peer: UUID) {
        isolated {
            guard loopbackOnly, let link = peers[peer] else { return }
            close(link)
        }
    }
}
