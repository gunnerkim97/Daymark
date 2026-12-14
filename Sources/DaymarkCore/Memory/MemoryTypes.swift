import CryptoKit
import Foundation

enum MemoryKey {
    // The workspace ISO 8601 encoder persists whole seconds. Return a
    // value that can be compared to a saved record immediately.
    static func second(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    private static let hex = Array("0123456789abcdef".utf8)
    static func digest(_ bytes: Data) -> String {
        let hash = SHA256.hash(data: bytes)
        var value = [UInt8]()
        value.reserveCapacity(64)
        for byte in hash {
            value.append(hex[Int(byte >> 4)])
            value.append(hex[Int(byte & 15)])
        }
        return String(decoding: value, as: UTF8.self)
    }
    static func fingerprint(_ value: String) -> String { digest(Data(value.utf8)) }
    static func make(_ prefix: String, _ values: String...) -> String {
        prefix + digest(Data(values.map { "\($0.utf8.count):\($0)" }.joined().utf8)).prefix(32)
    }
    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static func normalize(_ text: String) -> String {
        clean(text).precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

public enum MemoryClass: String, Codable, CaseIterable, Sendable {
    case semantic, episodic, procedural, preference, decision, negative, prospective
}

public enum MemoryOrigin: String, Codable, CaseIterable, Sendable {
    case deterministic, pattern, person, model, worker
}

public enum MemoryTrust: String, Codable, CaseIterable, Sendable {
    case confirmed, statement, inference, proposal, speculative, rejected
    public var established: Bool { self == .confirmed || self == .statement }
    public var label: String {
        switch self {
        case .confirmed: "Confirmed"
        case .statement: "Source says"
        case .inference: "Inference"
        case .proposal: "Proposed"
        case .speculative: "Possible link"
        case .rejected: "Rejected"
        }
    }
    var priority: Int {
        switch self {
        case .confirmed: 5
        case .statement: 4
        case .inference: 3
        case .proposal: 2
        case .speculative: 1
        case .rejected: 0
        }
    }
}

public struct MemoryEntity: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case task, project, note, question, session, routine, event, document, person
        case concept, process, topic, value, group, place, tool, choice, goal
    }
    public let id: String
    public let kind: Kind
    public let name: String
    public let aliases: [String]
    public init(_ kind: Kind, _ name: String, key: String? = nil, aliases: [String] = []) {
        let title = String(MemoryKey.clean(name).prefix(400))
        self.kind = kind
        self.name = title
        self.id = key ?? MemoryKey.make("e", kind.rawValue, MemoryKey.normalize(title))
        let names = aliases.map { String(MemoryKey.clean($0).prefix(140)) }.filter { !$0.isEmpty && $0 != title }
        self.aliases = Array(Set(names).sorted().prefix(32))
    }
    public static func record(_ kind: Kind, _ name: String, _ id: UUID) -> Self {
        Self(kind, name, key: MemoryKey.make("e", kind.rawValue, id.uuidString))
    }
}

/// Direction is preserved even when navigation traverses the reverse edge.
public struct MemoryPredicate: Codable, Hashable, Sendable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) {
        self.rawValue = String(rawValue.lowercased().prefix(80))
    }
    public var label: String { rawValue.replacingOccurrences(of: "_", with: " ") }
    public var valid: Bool {
        !rawValue.isEmpty && rawValue.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0) || $0 == "_" || CharacterSet.decimalDigits.contains($0)
        }
    }
    public static let singleValued: Set<String> = [
        "decided", "requires_version", "uses_storage", "has_status", "has_deadline", "has_owner",
        "prefers", "is_based_in", "chose", "replaces", "reports_to", "is_scheduled_for"
    ]
    public var unique: Bool { Self.singleValued.contains(rawValue) }
}

public struct MemorySourceKey: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let kind: String
    public let id: UUID
    public var key: String { kind + "/" + id.uuidString }
    public init(kind: String, id: UUID) { self.kind = kind; self.id = id }
    public init<T: Record>(_ record: T) { self.init(kind: T.kind, id: record.id) }
}

public struct MemoryEvidence: Codable, Equatable, Sendable, Identifiable {
    public let source: MemorySourceKey
    public let title: String
    public let revision: String
    public let location: String
    public let quote: String
    public let method: MemoryOrigin
    public let trust: MemoryTrust
    public let confidence: Double
    public let recordedAt: Date
    public var id: String { MemoryKey.make("v", source.key, revision, location, quote, method.rawValue) }
}

public struct MemoryFact: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let subject: MemoryEntity
    public let predicate: MemoryPredicate
    public let object: MemoryEntity
    public let project: UUID?
    public let category: MemoryClass
    public let trust: MemoryTrust
    public let confidence: Double
    public let method: MemoryOrigin
    public let evidence: [MemoryEvidence]
    public let evidenceCount: Int
    /// Only reviewed, revision-bound claims can earn a corroboration boost.
    public internal(set) var origins: MemoryOriginSummary? = nil
    public let validFrom: Date?
    public let validUntil: Date?
    public let supersededBy: String?
    public let negated: Bool
    public let updated: Date
    public let revision: String
    public var statement: String {
        let claim = "\(subject.name) \(predicate.label) \(object.name)"
        return negated ? "Negated claim “\(claim)”" : claim
    }
    public func active(at date: Date) -> Bool {
        (validFrom == nil || validFrom! <= date) && (validUntil == nil || date < validUntil!)
            && (supersededBy == nil || validUntil != nil) && trust != .rejected
    }
    public var readerText: String {
        let words = [statement, subject.aliases.joined(separator: " "), object.aliases.joined(separator: " ")]
            + evidence.prefix(3).map { $0.title + "\n" + $0.quote }
        return words.filter { !$0.isEmpty }.joined(separator: "\n")
    }
    var projectCode: String { project?.uuidString ?? "" }
    func edge(vectors: [[Float]] = []) -> RustFact {
        RustFact(id: id, subject: subject.id, predicate: predicate.rawValue, object: object.id,
                 text: readerText, project: projectCode, vectors: vectors, objectIsValue: object.kind == .value)
    }
}

public struct MemoryConflict: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let first: MemoryFact
    public let second: MemoryFact
    public let reason: String
    public var isConflict: Bool { first.active(at: Date()) && second.active(at: Date()) }
}

public enum MemoryBudget: Int, Codable, CaseIterable, Sendable {
    case compact = 500, normal = 2000, extended = 8000
}
