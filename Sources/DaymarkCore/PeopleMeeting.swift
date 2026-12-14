import Foundation

/// A meeting action is never assigned by comparing its owner with someone's
/// name. The user decides which side is accountable for every chosen row.
public struct PeopleMeetingPlan: Sendable {
    public enum Status: String, Sendable {
        case available, tracked, sameTitle, tooLong
    }

    public struct Row: Sendable, Identifiable {
        public var id: UUID { action.id }
        public let action: MeetingAction
        public let status: Status
        public let task: WorkItem?
        public let alreadyLinked: Bool
        public var mayLink: Bool { task != nil && !alreadyLinked && status == .available }
    }

    public let person: PersonRecord
    public let note: Note
    public let rows: [Row]

    private static func key(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public init(person: PersonRecord, note: Note, tasks: [WorkItem]) throws {
        guard person.noteIDs.contains(note.id), let meeting = note.displayMeeting else {
            throw DaymarkError("Choose a meeting linked to this person.")
        }
        self.person = person
        self.note = note
        let seen = Set(person.followUps.compactMap(\.meetingSource))
        let titles = Set(person.unresolved.map { Self.key($0.title) })
        let related = person.relatedTasks
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.rows = meeting.actions.map { action in
            let status: Status
            let title = action.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if seen.contains(.init(noteID: note.id, actionID: action.id)) { status = .tracked }
            else if titles.contains(Self.key(title)) { status = .sameTitle }
            else if title.count > 240 || title.utf8.count > 2_880 { status = .tooLong }
            else { status = .available }
            return Row(action: action, status: status, task: action.taskID.flatMap { byID[$0] },
                       alreadyLinked: action.taskID.map(related.contains) == true)
        }
    }

    fileprivate func selected(_ choices: [UUID: PersonRecord.Direction], links: Set<UUID>) throws -> [Row] {
        let chosen = rows.filter { choices[$0.id] != nil }
        guard !chosen.isEmpty, chosen.count == choices.count, chosen.allSatisfy({ $0.status == .available }),
              links.isSubset(of: Set(chosen.filter(\.mayLink).map(\.id))) else {
            throw DaymarkError("Review each selection and any existing task links.")
        }
        let titles = Set(chosen.map { Self.key($0.action.title) })
        guard chosen.count == titles.count else {
            throw DaymarkError("Two selected actions have the same title. Choose one or rename an action in Library.")
        }
        return chosen
    }
}

extension PeopleService {
    /// Adds only selected titles and dates to the profile. Existing task links
    /// are opt-in. The note and its tasks are checked but never rewritten.
    @discardableResult
    public func collect(_ plan: PeopleMeetingPlan, choices: [UUID: PersonRecord.Direction],
                        linking links: Set<UUID> = []) throws -> Change {
        let chosen = try plan.selected(choices, links: links)
        var next = plan.person
        var additions = [PersonRecord.FollowUp]()
        for row in chosen {
            guard let direction = choices[row.id] else { throw DaymarkError("Choose who owes each action.") }
            var item = PersonRecord.FollowUp(row.action.title, direction: direction, due: row.action.deadline)
            item.meetingSource = .init(noteID: plan.note.id, actionID: row.id)
            if links.contains(row.id) { item.taskID = row.task?.id }
            additions.append(item)
        }
        next.followUps.insert(contentsOf: additions, at: 0)
        return try database.transaction {
            let check = Triage(database: database)
            for row in chosen where links.contains(row.id) {
                if let task = row.task { try check.checked(task) }
            }
            return try save(next, replacing: plan.person, reviewedNote: plan.note)
        }
    }
}
