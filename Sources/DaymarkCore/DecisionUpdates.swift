import Foundation

/// Record what the user remembers telling someone. A linked person's name,
/// decision text and draft corrections never live in this record.
public struct DecisionAudience: Record {
    public static let kind = "decisionAudience"
    public enum State: String, Sendable, Codable, CaseIterable {
        case told, acknowledged, unnecessary
    }

    public struct Event: Identifiable, Equatable, Codable, Sendable {
        public let id: UUID
        public let version: Int
        public let state: State
        @RequiredCivilDay public var day: Date
        public let reason: String
        let fingerprint: String
        public var communicated: Bool { state != .unnecessary }
    }

    public struct Member: Identifiable, Equatable, Codable, Sendable {
        public let id: UUID
        public let personID: UUID?
        let localLabel: String?
        public internal(set) var events: [Event]
        public var lastTold: Event? { events.last { $0.communicated } }
        public func event(_ versionID: UUID) -> Event? { events.first { $0.id == versionID } }
    }

    public let id: UUID
    public internal(set) var revision: UUID
    public internal(set) var members: [Member]
    public internal(set) var shareCounts: Bool
    init(_ series: UUID) {
        id = series
        revision = UUID()
        members = []
        shareCounts = false
    }
    public func refers(to id: UUID) -> Bool {
        members.contains { $0.event(id) != nil }
    }
}

public enum UpdateNeed: String, CaseIterable, Sendable, Identifiable {
    case correction, introduction, waiting, acknowledged, unnecessary
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .correction: "Needs update"
        case .introduction: "Not yet told"
        case .waiting: "Told"
        case .acknowledged: "Acknowledged"
        case .unnecessary: "No update needed"
        }
    }
}

public struct UpdateContact: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let role: String
    public init(_ person: PersonRecord) {
        id = person.id
        name = person.name
        role = person.role
    }
}

public struct DecisionUpdateBoard: Identifiable, Equatable, Sendable {
    public struct Version: Identifiable, Sendable, Equatable {
        public let id: UUID
        public let number: Int
        public let title: String
        public let timestamp: Date
        let fingerprint: String
        init(_ note: Note) {
            id = note.id
            number = note.decision?.number ?? 0
            title = note.title
            timestamp = note.createdAt
            fingerprint = DecisionRecord.Source(note).fingerprint
        }
    }

    public struct Row: Identifiable, Sendable, Equatable {
        public let member: DecisionAudience.Member
        public let name: String
        public let role: String
        public let need: UpdateNeed
        public var id: UUID { member.id }
        public var shortCode: String? { member.personID.map { String($0.uuidString.prefix(5)) } }
        public var secondary: String {
            if let code = shortCode { return role.isEmpty ? code : "\(code)  \(role)" }
            if let event = member.lastTold { return "Told v\(event.version)" }
            return "Temporary label"
        }
    }

    public let id: UUID
    public let topic: String
    public let versions: [Version]
    public let rows: [Row]
    public let problem: String?
    public let contactsEnabled: Bool
    let saved: DecisionAudience?

    public var current: Version? { problem == nil ? versions.last : nil }
    public var shareCounts: Bool { saved?.shareCounts ?? false }
    public var tracked: Bool { saved != nil }
    public var pending: [Row] { rows.filter { $0.need == .correction || $0.need == .introduction } }
    public var waiting: [Row] { rows.filter { $0.need == .waiting } }
    public func row(_ member: UUID) -> Row? { rows.first { $0.id == member } }
    public func version(_ id: UUID) -> Version? { versions.first { $0.id == id } }

    public static func list(index: DecisionIndex, audiences: [DecisionAudience], contacts: [PersonRecord]?) -> [Self] {
        let existing = Dictionary(audiences.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let directory = contacts.map { Dictionary($0.map { ($0.id, UpdateContact($0)) }, uniquingKeysWith: { a, _ in a }) }
        var boards = [Self]()
        let heads = Set(index.latest.compactMap { $0.decision?.seriesID })
        for note in index.latest {
            guard let record = note.decision else { continue }
            let saved = existing[record.seriesID]
            if saved == nil && index.state(of: note) != .current { continue }
            boards.append(Self(series: record.seriesID, head: note, index: index, saved: saved, directory: directory))
        }
        for saved in audiences where !heads.contains(saved.id) {
            boards.append(Self(series: saved.id, head: nil, index: index, saved: saved, directory: directory))
        }
        return boards
    }

    init(series: UUID, head: Note?, index: DecisionIndex, saved: DecisionAudience?, directory: [UUID: UpdateContact]?) {
        id = series
        self.saved = saved
        contactsEnabled = directory != nil
        topic = head?.decision?.topic ?? "Decision unavailable"
        let history = head.map { Array(index.history(of: $0).reversed()) } ?? []
        let issue = Self.issue(head: head, series: series, history: history, index: index, saved: saved)
        problem = issue
        guard let head, issue == nil else { versions = []; rows = []; return }
        versions = history.map(Version.init)
        rows = (saved?.members ?? []).compactMap { member in
            let name: String, role: String
            if let key = member.personID {
                guard let person = directory?[key] else { return nil }
                name = person.name
                role = person.role
            } else {
                name = member.localLabel ?? "Participant"
                role = ""
            }
            let need: UpdateNeed
            switch member.event(head.id)?.state {
            case .told: need = .waiting
            case .acknowledged: need = .acknowledged
            case .unnecessary: need = .unnecessary
            case nil: need = member.lastTold == nil ? .introduction : .correction
            }
            return Row(member: member, name: name, role: role, need: need)
        }
    }

    private static func issue(head: Note?, series: UUID, history: [Note], index: DecisionIndex,
                              saved: DecisionAudience?) -> String? {
        guard let head, let record = head.decision else { return "The original decision is missing." }
        if index.state(of: head) == .retired { return "This topic is retired. Reopen it in Library to track changes again." }
        let branch = "The decision history has a gap or a competing revision. Review it in Library."
        guard index.state(of: head) == .current, record.number == history.count else { return branch }
        for (offset, note) in history.enumerated() {
            let prior = offset == 0 ? nil : history[offset - 1].id
            let next = offset + 1 == history.count ? nil : history[offset + 1].id
            guard let item = note.decision, item.valid(in: note), item.seriesID == series,
                  item.number == offset + 1, item.previousID == prior, item.replacedBy == next else { return branch }
        }
        guard let saved else { return nil }
        let altered = "A recorded conversation refers to a changed decision. Review the original before preparing an update."
        guard saved.id == series, Set(saved.members.map(\.id)).count == saved.members.count else { return altered }
        var hashes = [UUID: String]()
        for member in saved.members {
            var prior = 0
            var lastDate: Date?
            for event in member.events {
                guard event.version > prior, event.version <= history.count,
                      lastDate.map({ $0 <= event.day }) ?? true else { return altered }
                let note = history[event.version - 1]
                guard note.id == event.id else { return altered }
                if hashes[note.id] == nil { hashes[note.id] = DecisionRecord.Source(note).fingerprint }
                guard hashes[note.id] == event.fingerprint else { return altered }
                prior = event.version
                lastDate = event.day
            }
        }
        return nil
    }

    public func correction(for id: UUID) -> String? {
        guard let current, let row = row(id), row.need == .correction || row.need == .introduction else { return nil }
        if let old = row.member.lastTold, let original = version(old.id) {
            if original.title == current.title { return "The decision has been reviewed again. \(current.title)" }
            return "An update to the earlier decision\n\nPreviously\n\(original.title)\n\nNow\n\(current.title)"
        }
        return current.title
    }
}
