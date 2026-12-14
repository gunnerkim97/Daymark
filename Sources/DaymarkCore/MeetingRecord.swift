import Foundation

/// A task link is a reference, not a snapshot of the task's current fields.
/// Keep the commitment as written, even if a task later changes or disappears.
public struct MeetingAction: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var owner: String
    @CivilDay public var deadline: Date?
    public internal(set) var taskID: UUID?

    public init(title: String, owner: String = "", deadline: Date? = nil) {
        self.id = UUID()
        self.title = title
        self.owner = owner
        self.deadline = deadline.map(Calendar.current.startOfDay(for:))
    }
}

/// Authored meeting details embedded in a normal Library note. No calendar
/// event identifiers, accounts or attendees are read by this type.
public struct MeetingRecord: Codable, Equatable, Sendable {
    @RequiredCivilDay public var day: Date
    public var agenda: String
    public internal(set) var preparation: MeetingPrepLinks?
    public var discussion: String
    public var decisions: String
    public var actions: [MeetingAction]
    public static let maximumActions = 200

    public init(day: Date = Date(), agenda: String = "", discussion: String = "",
                decisions: String = "", actions: [MeetingAction] = []) {
        self.day = Calendar.current.startOfDay(for: day)
        self.agenda = agenda
        self.discussion = discussion
        self.decisions = decisions
        self.actions = actions
    }

    public func validate() throws {
        func valid(_ date: Date) -> Bool {
            let cal = Calendar(identifier: .gregorian)
            return cal.component(.era, from: date) == 1 && (1...9999).contains(cal.component(.year, from: date))
        }
        guard valid(day) else { throw DaymarkError("Choose a meeting date between years 1 and 9999.") }
        for section in [agenda, discussion, decisions] {
            guard section.utf8.count <= 1_048_576, !section.contains("\0") else {
                throw DaymarkError("Use up to 1 MB of plain text in each meeting section.")
            }
        }
        try preparation?.validate()
        let links = actions.compactMap(\.taskID)
        guard actions.count <= Self.maximumActions, Set(actions.map(\.id)).count == actions.count,
              links.count == Set(links).count else {
            throw DaymarkError("Use up to \(Self.maximumActions) actions and link each task only once.")
        }
        for item in actions {
            guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  item.title.utf8.count <= 8192, item.owner.utf8.count <= 512,
                  !item.title.contains("\0"), !item.owner.contains("\0"),
                  !item.title.contains(where: \.isNewline), !item.owner.contains(where: \.isNewline),
                  item.deadline.map(valid) ?? true else {
                throw DaymarkError("Use a single line for each action and owner. Check the deadline and title.")
            }
        }
    }

    /// The Markdown survives plain-text exports and is the searchable text
    /// supplied to Library. Deliberately omit mutable completion states.
    public var markdown: String {
        func dayText(_ date: Date) -> String {
            AgentUsageReport.dayKey(date, calendar: Calendar(identifier: .gregorian))
        }
        var sections = ["**Meeting**  \(dayText(day))"]
        for (title, text) in [("Agenda", agenda), ("Discussion", discussion), ("Decisions", decisions)] {
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append("## \(title)\n\n" + text)
            }
        }
        if !actions.isEmpty {
            let lines = actions.map { action -> String in
                var line = "- " + action.title
                if !action.owner.isEmpty { line += "\n    - Owner  " + action.owner }
                if let due = action.deadline { line += "\n    - Due  " + dayText(due) }
                if let id = action.taskID { line += "\n    - [Open in Daymark](\(DaymarkLink.record(.task, id).address))" }
                return line
            }
            sections.append("## Actions\n\n" + lines.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }
}
