import Foundation

/// A durable multi-value register for an explicitly selected set of workspace
/// records. Transport authenticates the sender. Call only with the intersection
/// negotiated for that peer. One chunk is outstanding per direction per peer.
public final class SyncReplica: @unchecked Sendable {
    public static let supportedKinds: Set<String> = ["task", "project", "note", "habit", "diaryEntry"]

    static let chunkLimit = 512 * 1024
    static let batchLimit = 16 * 1024 * 1024
    let db: ReplicaDatabase
    let deviceID: UUID
    let kinds: Set<String>
    let validateRecord: @Sendable (String, UUID, Data) throws -> Void

    private let mutex = NSLock()
    private var outbound = [UUID: Batch]()
    private var inbound = [UUID: Partial]()

    /// Opening a replica retires any earlier replica of the same workspace.
    /// The workspace database must already be open. The validator should
    /// decode and check the record only, without accessing this instance.
    public init(databaseURL: URL, deviceID: UUID, kinds: Set<String>,
                validate: @escaping @Sendable (String, UUID, Data) throws -> Void) throws {
        guard kinds.isSubset(of: Self.supportedKinds) else { throw SyncReplicaError.scope }
        self.deviceID = deviceID
        self.kinds = kinds
        self.validateRecord = validate
        db = try ReplicaDatabase(url: databaseURL)
        try db.transaction { try db.setup(kinds: kinds) }
    }

    /// Keep previously observed clocks and unresolved conflicts while disabling
    /// the change triggers. New permissions reconcile changes made while paused.
    public static func pauseTracking(databaseURL: URL) throws {
        let db = try ReplicaDatabase(url: databaseURL)
        try db.transaction { try db.setup(kinds: []) }
    }

    func locked<T>(_ body: () throws -> T) rethrows -> T {
        mutex.lock()
        defer { mutex.unlock() }
        return try body()
    }

    func checkScope() throws {
        guard try db.tracked() == kinds else { throw SyncReplicaError.scope }
    }

    struct Batch {
        let kind: String
        let upto: Int64
        let bytes: Data
        let count: Int
        let digest: Data
        let nonce = UUID()
        var offset = 0

        init(kind: String, upto: Int64, bytes: Data, count: Int) {
            self.kind = kind
            self.upto = upto
            self.bytes = bytes
            self.count = count
            self.digest = ReplicaVersion.hash(bytes)
        }
    }

    private struct Partial {
        let nonce: UUID
        let digest: Data
        let size: Int
        let kind: String
        var bytes = Data()
    }

    private struct Frame: Codable {
        var version: Int
        var sender: UUID
        var recipient: UUID
        let nonce: UUID
        let kind: String
        let digest: Data
        let size: Int
        let offset: Int
        var chunk: Data?
        var restart: Bool

        func receipt(_ changes: Int, restart: Bool = false) throws -> SyncReceipt {
            var response = self
            response.sender = recipient
            response.recipient = sender
            response.chunk = nil
            response.restart = restart
            return SyncReceipt(acknowledgment: try replicaEncoded(response), changedRecords: changes, acknowledgedRecords: 0)
        }
    }

    /// Retry this exact chunk until the corresponding acknowledgment arrives.
    /// A new instance starts again at the last completely acknowledged batch.
    public func nextFrame(for peer: UUID, kinds scope: Set<String>) throws -> Data? {
        try locked {
            guard peer != deviceID, scope.isSubset(of: kinds) else { throw SyncReplicaError.scope }
            if let old = outbound[peer], !scope.contains(old.kind) { outbound[peer] = nil }
            if let old = inbound[peer], !scope.contains(old.kind) { inbound[peer] = nil }
            guard !scope.isEmpty else { return nil }
            try checkScope()
            if outbound[peer] == nil {
                guard outbound.count < 32 else { throw SyncReplicaError.capacity }
                outbound[peer] = try db.transaction {
                    try checkScope()
                    return try batch(for: peer, kinds: scope)
                }
            }
            guard let current = outbound[peer] else { return nil }
            let end = min(current.bytes.count, current.offset + Self.chunkLimit)
            let frame = Frame(version: 1, sender: deviceID, recipient: peer, nonce: current.nonce,
                              kind: current.kind, digest: current.digest, size: current.bytes.count,
                              offset: current.offset, chunk: current.bytes.subdata(in: current.offset..<end),
                              restart: false)
            return try replicaEncoded(frame)
        }
    }

    /// Only the explicitly addressed peer can acknowledge a batch. Final
    /// acknowledgments follow a successful merge of every item in one transaction.
    public func receive(_ data: Data, from peer: UUID, kinds scope: Set<String>) throws -> SyncReceipt {
        try locked {
            guard data.count <= Self.chunkLimit + 4096,
                  let frame = try? PropertyListDecoder().decode(Frame.self, from: data),
                  frame.version == 1, frame.sender == peer, frame.recipient == deviceID, peer != deviceID,
                  frame.digest.count == 32, (1...Self.batchLimit).contains(frame.size),
                  (0..<frame.size).contains(frame.offset), frame.offset % Self.chunkLimit == 0 else {
                throw SyncReplicaError.invalid
            }
            guard scope.isSubset(of: kinds), scope.contains(frame.kind) else { throw SyncReplicaError.scope }
            try checkScope()
            guard let chunk = frame.chunk else {
                let count = try acknowledge(frame, peer: peer)
                return SyncReceipt(acknowledgment: nil, changedRecords: 0, acknowledgedRecords: count)
            }
            guard !frame.restart, chunk.count == min(Self.chunkLimit, frame.size - frame.offset) else {
                throw SyncReplicaError.invalid
            }
            if frame.offset == 0 {
                guard inbound[peer] != nil || inbound.count < 32 else { throw SyncReplicaError.capacity }
                inbound[peer] = Partial(nonce: frame.nonce, digest: frame.digest, size: frame.size, kind: frame.kind)
            }
            guard var partial = inbound[peer], partial.nonce == frame.nonce, partial.kind == frame.kind,
                  partial.digest == frame.digest, partial.size == frame.size, partial.bytes.count == frame.offset else {
                // A relaunched receiver no longer has earlier chunks in memory.
                return try frame.receipt(0, restart: true)
            }
            inbound[peer] = nil
            partial.bytes.append(chunk)
            if partial.bytes.count < frame.size {
                inbound[peer] = partial
                return try frame.receipt(0)
            }
            guard ReplicaVersion.hash(partial.bytes) == frame.digest else { throw SyncReplicaError.invalid }
            return try frame.receipt(merge(partial.bytes, kind: frame.kind))
        }
    }

    private func acknowledge(_ frame: Frame, peer: UUID) throws -> Int {
        guard let sent = outbound[peer], sent.nonce == frame.nonce, sent.kind == frame.kind,
              sent.digest == frame.digest, sent.offset == frame.offset, sent.bytes.count == frame.size else { return 0 }
        if frame.restart {
            outbound[peer]?.offset = 0
        } else if frame.offset + Self.chunkLimit < frame.size {
            outbound[peer]?.offset += Self.chunkLimit
        } else {
            try db.transaction {
                try checkScope()
                try db.run("""
                    INSERT INTO sync_sent(peer,kind,upto) VALUES(?,?,?)
                    ON CONFLICT(peer,kind) DO UPDATE SET upto=MAX(upto,excluded.upto)
                    """, [peer.uuidString, sent.kind, String(sent.upto)])
            }
            outbound[peer] = nil
            return sent.count
        }
        return 0
    }

    /// Release in-flight bytes when a peer goes offline. Its durable cursor
    /// remains, so a reconnect will retry only unfinished work.
    public func disconnected(_ peer: UUID) {
        locked {
            inbound[peer] = nil
            outbound[peer] = nil
        }
    }

    /// Forget delivery progress when pairing with a replacement workspace.
    public func forget(peer: UUID) throws {
        try locked {
            try db.transaction {
                try checkScope()
                try db.run("DELETE FROM sync_sent WHERE peer=?", [peer.uuidString])
            }
            inbound[peer] = nil
            outbound[peer] = nil
        }
    }
}
