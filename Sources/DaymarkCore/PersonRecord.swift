import Foundation

/// One manually maintained relationship. Nothing here comes from Contacts,
/// Calendar or an external account. Meetings and tasks remain separate records.
public struct PersonRecord: Record {
    public static let kind = "person"
    public static let logLimit = 1_000
    public static let followUpLimit = 500
    public static let linkLimit = 100

    public enum Tint: String, Codable, CaseIterable, Sendable {
        case coral, blue, violet, green, teal, orange
    }

    public enum Channel: String, Codable, CaseIterable, Sendable {
        case meeting, call, message, email, other

        public var label: String {
            switch self {
            case .meeting: return "Meeting"
            case .call: return "Call"
            case .message: return "Message"
            case .email: return "Email"
            case .other: return "Other"
            }
        }
    }

    public struct Conversation: Identifiable, Equatable, Codable, Sendable {
        public let id: UUID
        @RequiredCivilDay public var day: Date
        public var channel: Channel
        public var text: String

        public init(day: Date, channel: Channel, text: String = "") {
            id = UUID()
            self.day = Calendar.current.startOfDay(for: day)
            self.channel = channel
            self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    public enum Direction: String, CaseIterable, Codable, Sendable {
        case promised, waiting

        public var label: String { self == .promised ? "I promised" : "Waiting for" }
    }

    public struct MeetingSource: Hashable, Codable, Sendable {
        public let noteID: UUID
        public let actionID: UUID
    }

    public struct FollowUp: Identifiable, Equatable, Codable, Sendable {
        public let id: UUID
        public var direction: Direction
        public var title: String
        @CivilDay public var due: Date?
        public private(set) var resolvedAt: Date?
        public var taskID: UUID?
        public internal(set) var meetingSource: MeetingSource?

        public init(_ title: String, direction: Direction, due: Date? = nil) {
            self.id = UUID()
            self.direction = direction
            self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            self.due = due.map(Calendar.current.startOfDay(for:))
        }

        public mutating func resolve(_ value: Bool, now: Date = Date()) {
            resolvedAt = value ? Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)) : nil
        }
    }

    public let id: UUID
    @RequiredCivilDay public private(set) var added: Date
    public var name: String
    public var role: String
    public var context: String
    public var tint: Tint
    public var cadence: Int?
    @CivilDay public var nextContact: Date?
    public var conversations: [Conversation] = []
    public var followUps: [FollowUp] = []
    public var taskIDs: [UUID] = []
    public var noteIDs: [UUID] = []

    public init(name: String, role: String = "", context: String = "", tint: Tint = .coral,
                cadence: Int? = nil, nextContact: Date? = nil, added: Date = Date()) {
        id = UUID()
        self.added = Calendar.current.startOfDay(for: added)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.role = role.trimmingCharacters(in: .whitespacesAndNewlines)
        self.context = context.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tint = tint
        self.cadence = cadence
        self.nextContact = nextContact.map(Calendar.current.startOfDay(for:))
    }

    public mutating func unlinkNote(_ id: UUID) {
        noteIDs.removeAll { $0 == id }
        for index in followUps.indices where followUps[index].meetingSource?.noteID == id {
            followUps[index].meetingSource = nil
        }
    }

    public var relatedTasks: Set<UUID> { Set(taskIDs + followUps.compactMap(\.taskID)) }
    public var lastContact: Date? { conversations.map(\.day).max() }

    /// An explicit next date overrides the usual interval. A conversation
    /// on or after that date consumes the one-off override. Logging yesterday
    /// still preserves a plan to meet tomorrow.
    public func nextDate(calendar: Calendar = .current) -> Date? {
        if let nextContact { return calendar.startOfDay(for: nextContact) }
        guard let cadence, (1...365).contains(cadence) else { return nil }
        return Planner(calendar: calendar).addingDays(cadence, to: lastContact ?? added)
    }

    public mutating func log(_ entry: Conversation, now: Date = Date(), calendar: Calendar = .current) throws {
        guard calendar.startOfDay(for: entry.day) <= calendar.startOfDay(for: now) else {
            throw DaymarkError("Choose today or an earlier conversation. Use Next check-in for a future date.")
        }
        let changedDay: Bool
        if let index = conversations.firstIndex(where: { $0.id == entry.id }) {
            changedDay = conversations[index].day != entry.day
            conversations[index] = entry
        } else {
            changedDay = true
            conversations.insert(entry, at: 0)
        }
        if changedDay, let nextContact, entry.day >= nextContact { self.nextContact = nil }
    }

    public var recentFirst: [Conversation] { conversations.sorted { $0.day > $1.day } }

    public var unresolved: [FollowUp] {
        followUps.filter { $0.resolvedAt == nil }.sorted { lhs, rhs in
            (lhs.due ?? .distantFuture) < (rhs.due ?? .distantFuture)
        }
    }

    /// Only explicitly selected open titles enter the unsaved meeting draft.
    /// Names, roles and history remain local until the person chooses a title.
    public func draftMeeting(selected: Set<UUID>, named: Bool, day: Date) throws -> MeetingDraft {
        let requested = unresolved.filter { selected.contains($0.id) }
        guard requested.count == selected.count else {
            throw DaymarkError("A selected follow-up changed. Review the open items again.")
        }
        var result = MeetingDraft(day: day)
        result.title = named ? "Meeting with \(name)" : "Meeting"
        let groups: [String] = Direction.allCases.compactMap { direction in
            let titles = requested.filter { $0.direction == direction }.map { "- " + $0.title }
            return titles.isEmpty ? nil : "### \(direction.label)\n" + titles.joined(separator: "\n")
        }
        result.meeting.agenda = groups.joined(separator: "\n\n")
        return result
    }

    public func validate() throws {
        func readable(_ value: String, limit: Int, required: Bool = false, lines: Bool = false) -> Bool {
            (!required || !value.isEmpty) && !value.contains("\0") &&
                value.utf8.count <= limit * 12 && value.count <= limit &&
                (lines || !value.contains(where: \.isNewline)) &&
                value == value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let calendar = Calendar(identifier: .gregorian)
        func valid(_ value: Date?) -> Bool {
            guard let value else { return true }
            return calendar.component(.era, from: value) == 1 &&
                (1...9999).contains(calendar.component(.year, from: value))
        }

        guard readable(name, limit: 100, required: true), readable(role, limit: 120),
              readable(context, limit: 1_200, lines: true) else {
            throw DaymarkError("Enter a name of up to 100 characters, a short role and up to 1,200 characters of context.")
        }
        guard cadence.map({ (1...365).contains($0) }) ?? true, valid(added), valid(nextContact), valid(nextDate()) else {
            throw DaymarkError("Choose a valid check-in date or an interval of 1 to 365 days.")
        }
        let ids = conversations.map(\.id) + followUps.map(\.id)
        guard Set(ids).count == ids.count, !ids.contains(id) else { throw DaymarkError("Check for duplicate entries.") }
        guard conversations.count <= Self.logLimit,
              conversations.allSatisfy({ valid($0.day) && readable($0.text, limit: 2_000, lines: true) }) else {
            throw DaymarkError("Keep up to 1,000 dated conversations with 2,000 characters per entry.")
        }
        guard followUps.count <= Self.followUpLimit, followUps.allSatisfy({
            readable($0.title, limit: 240, required: true) && valid($0.due) && valid($0.resolvedAt)
        }) else { throw DaymarkError("Keep up to 500 follow-ups with a single line of up to 240 characters each.") }
        let sources = followUps.compactMap(\.meetingSource)
        let notes = Set(noteIDs)
        guard Set(sources).count == sources.count, sources.allSatisfy({ notes.contains($0.noteID) }) else {
            throw DaymarkError("Use each linked meeting action only once.")
        }
        let links = taskIDs + noteIDs + followUps.compactMap(\.taskID)
        guard taskIDs.count <= Self.linkLimit, noteIDs.count <= Self.linkLimit,
              Set(links).count == links.count, !links.contains(id) else {
            throw DaymarkError("Choose each record once. Keep up to 100 references of each kind.")
        }
    }
}
