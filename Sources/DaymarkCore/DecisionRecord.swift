import CryptoKit
import Foundation

/// Each revision is a readable Library note. The title is the decision,
/// the body records the reasoning, and note links keep the history traversable.
public struct DecisionRecord: Codable, Equatable, Sendable {
    public static let sourceLimit = 12
    public enum State: String, Codable, Sendable {
        case current, replaced, retired, unresolved
    }

    public struct Source: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let fingerprint: String
        public init(_ note: Note) {
            self.id = note.id
            var hash = SHA256()
            for value in [note.title, note.body, note.sourceURL ?? ""] {
                hash.update(data: Data(String(value.utf8.count).utf8))
                hash.update(data: [0])
                hash.update(data: Data(value.utf8))
            }
            fingerprint = Data(hash.finalize()).base64EncodedString()
        }
        public func matches(_ note: Note) -> Bool { self == Source(note) }
    }

    public let topic: String
    public let seriesID: UUID
    public let number: Int
    public let previousID: UUID?
    public internal(set) var replacedBy: UUID?
    public let retired: Bool
    public let sources: [Source]
    @CivilDay public var reviewOn: Date?

    public func valid(in note: Note) -> Bool {
        let series = (number == 1 && previousID == nil && seriesID == note.id) ||
                     (number > 1 && previousID != nil && seriesID != note.id)
        return series && number <= 1_000_000 && previousID != note.id && replacedBy != note.id &&
            !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && topic.count <= 160 &&
            !topic.contains(where: \.isNewline) && !note.title.isEmpty && note.title.count <= 240 &&
            note.body.count <= 24_000 && note.meeting == nil && note.digest == nil &&
            sources.count <= Self.sourceLimit && Set(sources.map(\.id)).count == sources.count &&
            sources.allSatisfy { $0.id != note.id && $0.id != previousID && Data(base64Encoded: $0.fingerprint)?.count == 32 } &&
            (!retired || reviewOn == nil)
    }
}

public struct DecisionIndex: Sendable {
    public let entries: [Note]
    public let latest: [Note]
    public let byID: [UUID: Note]
    private let groups: [UUID: [Note]]

    public init(notes: [Note]) {
        entries = notes.filter { $0.decision != nil }.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let topics = Dictionary(grouping: entries) { $0.decision?.seriesID ?? $0.id }.mapValues { values in
            values.sorted {
                let a = $0.decision?.number ?? 0, b = $1.decision?.number ?? 0
                return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
            }
        }
        groups = topics
        latest = entries.filter { topics[$0.decision?.seriesID ?? $0.id]?.first?.id == $0.id }
    }

    public func history(of note: Note) -> [Note] {
        guard let id = note.decision?.seriesID else { return [] }
        return groups[id] ?? []
    }

    public func state(of note: Note) -> DecisionRecord.State {
        guard let record = note.decision, record.valid(in: note), let history = groups[record.seriesID],
              let last = history.first?.decision else { return .unresolved }
        if record.number < last.number { return .replaced }
        // Importing two independently revised copies may create conflicting heads.
        // Never choose one based on its title, timestamp or arrival order.
        if history.dropFirst().first?.decision?.number == record.number || record.replacedBy != nil { return .unresolved }
        return record.retired ? .retired : .current
    }

    public func contextLabel(_ note: Note) -> String? {
        guard let record = note.decision else { return nil }
        return "Decision v\(record.number) (\(state(of: note).rawValue))"
    }

    public func due(_ note: Note, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let date = note.decision?.reviewOn, state(of: note) == .current else { return false }
        return calendar.startOfDay(for: date) <= calendar.startOfDay(for: now)
    }
}
