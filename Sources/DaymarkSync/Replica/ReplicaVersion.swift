import CryptoKit
import Foundation

public enum SyncReplicaError: LocalizedError, Sendable {
    case storage, scope, invalid, capacity, stale

    public var errorDescription: String? {
        switch self {
        case .storage: return "Daymark couldn’t update the local sync records. Check disk space or try again."
        case .scope: return "The devices need matching permissions for this type of record."
        case .invalid: return "Daymark couldn’t verify a sync update. No part of it was applied."
        case .capacity: return "This update exceeds the sync size or version limit. Your local records are unchanged."
        case .stale: return "This conflict changed. Review the latest versions before choosing one."
        }
    }
}

public struct SyncReceipt: Sendable {
    public let acknowledgment: Data?
    /// Includes newly discovered conflicts, even if the visible row was unchanged.
    public let changedRecords: Int
    /// Only the final chunk of a batch acknowledges records.
    public let acknowledgedRecords: Int
}

public struct SyncConflict: Identifiable, Sendable {
    public let id: String
    public let kind: String
    public let recordID: UUID
    /// A nil body denotes a deletion.
    public let current: Data?
    public let alternate: Data?
}

struct ReplicaItem: Codable {
    let id: UUID
    var heads: [ReplicaVersion]
}

/// A multi-value register per (kind, id). An absent body with an empty digest
/// is a tombstone. A stored winner has a digest but uses the live records table
/// for its bytes. Every version sent over the wire carries its own full body.
struct ReplicaVersion: Codable, Equatable {
    var clock: [String: Int64]
    let digest: Data
    var body: Data?

    static func hash(_ body: Data?) -> Data {
        body.map { Data(SHA256.hash(data: $0)) } ?? Data()
    }

    static func validate(_ clock: [String: Int64]) throws {
        guard (1...128).contains(clock.count), clock.allSatisfy({ key, value in
            UUID(uuidString: key)?.uuidString == key && (1...1_000_000_000_000).contains(value)
        }) else { throw SyncReplicaError.invalid }
    }

    private var identity: String {
        clock.keys.sorted().map { $0 + "=" + String(clock[$0]!) }.joined(separator: ",")
            + ":" + digest.base64EncodedString()
    }

    private func supersedes(_ prior: Self) -> Bool {
        clock != prior.clock && prior.clock.allSatisfy { clock[$0.key, default: 0] >= $0.value }
    }

    // Monotone total order independent of wall clocks and delivery order.
    // Distinct payloads with identical clocks (e.g. a restored backup) also
    // remain recoverable. A delete wins an otherwise tied generation.
    private static func preferred(_ lhs: Self, _ rhs: Self) -> Bool {
        let a = lhs.clock.values.reduce(0, +), b = rhs.clock.values.reduce(0, +)
        if a != b { return a > b }
        if lhs.digest.isEmpty != rhs.digest.isEmpty { return lhs.digest.isEmpty }
        return lhs.identity > rhs.identity
    }

    static func frontier(_ versions: [Self]) throws -> [Self] {
        var seen = Set<String>()
        let unique = versions.filter { seen.insert($0.identity).inserted }
        let remaining = unique.filter { version in !unique.contains { $0.supersedes(version) } }
        guard (1...32).contains(remaining.count) else { throw SyncReplicaError.capacity }
        return remaining.sorted(by: preferred)
    }

    /// A normal edit replaces only the displayed value. A conflict choice
    /// additionally resolves the reviewed alternate. Other bodies stay live.
    static func edited(_ versions: [Self], by device: UUID, body: Data?, resolving selected: Data? = nil) throws -> [Self] {
        var clock = [String: Int64]()
        var retained = [Self]()
        for head in versions {
            if head.digest == versions.first?.digest || head.digest == selected {
                clock.merge(head.clock, uniquingKeysWith: max)
            } else {
                retained.append(head)
            }
        }
        // This device might already own a concurrent hidden value. Start a
        // separate causal branch in that case to avoid overwriting it.
        let id = device.uuidString
        let forks = retained.contains { $0.clock[id, default: 0] > clock[id, default: 0] }
        // Reuse this branch on later keystrokes while the same alternate
        // remains open. A new random actor on every edit would exhaust the clock.
        var actor = id
        if forks {
            let seed = id + "/" + retained.map(\.identity).sorted().joined(separator: "|")
            actor = hash(Data(seed.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)).uuidString }
        }
        clock[actor, default: 0] += 1
        try validate(clock)
        var edit = Self(clock: clock, digest: hash(body), body: body)
        // Joining two clocks can cover a third, independent version. Keep
        // that unreviewed value as a separate branch on this explicit edit.
        for index in retained.indices where edit.supersedes(retained[index]) {
            retained[index].clock[UUID().uuidString] = 1
            try validate(retained[index].clock)
            if retained[index].clock.values.reduce(0, +) >= edit.clock.values.reduce(0, +) {
                edit.clock[actor, default: 0] += 1
                try validate(edit.clock)
            }
        }
        return try frontier(retained + [edit])
    }

    static func conflicts(kind: String, id: UUID, heads: [Self]) -> [SyncConflict] {
        guard let winner = heads.first, heads.count > 1 else { return [] }
        var displayed = Set([winner.digest])
        let key = kind + "/" + id.uuidString + "/" + heads.map(\.identity).joined(separator: "|")
        return heads.compactMap { version in
            guard displayed.insert(version.digest).inserted else { return nil }
            let token = hash(Data((key + "/" + version.identity).utf8)).base64EncodedString()
            return SyncConflict(id: token, kind: kind, recordID: id, current: winner.body, alternate: version.body)
        }
    }
}

func replicaEncoded<T: Encodable>(_ value: T) throws -> Data {
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    return try encoder.encode(value)
}
