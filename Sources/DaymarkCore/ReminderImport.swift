import Foundation

/// One-way copies become normal tasks. Confirmation requires a fresh,
/// independently fetched snapshot of the chosen source list.
public struct ReminderImport: Sendable {
    public static let selectionLimit = 200
    public static let listLimit = 10_000

    public enum Timing: String, CaseIterable, Sendable {
        case deadline = "Deadline"
        case planned = "Planned day"
        case omit = "No date"
    }

    /// Fields shown in the comparison popover are part of the review. Changes
    /// to these fields must invalidate a decision to copy a title match.
    public struct Existing: Identifiable, Sendable, Equatable {
        public let id: UUID
        public let title: String
        public let projectID: UUID?
        public let day: Date?
        public let minute: Int?
        public let deadline: Date?
        public let done: Bool

        fileprivate init(_ item: WorkItem) {
            id = item.id
            title = item.title
            projectID = item.projectID
            day = item.day
            minute = item.minute
            deadline = item.deadline
            done = item.isDone
        }
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public enum Match: Sendable, Equatable {
            case new, copied, sameTitle, repeatedTitle, invalid
        }

        public let reminder: ReminderCandidate
        public let match: Match
        public let existing: [Existing]
        public var id: UUID { reminder.id }
        public var canCopy: Bool { match != .copied && match != .invalid }
        public var suggested: Bool { match == .new && !reminder.dateIssue }

        fileprivate func task(projectID: UUID?, timing: Timing, now: Date) -> WorkItem {
            var item = WorkItem(title: reminder.title)
            item.id = id
            item.createdAt = now
            item.projectID = projectID
            item.priority = reminder.priority
            if timing == .deadline { item.deadline = reminder.day }
            if timing == .planned { item.day = reminder.day }
            return item
        }
    }

    public struct Review: Sendable {
        public let rows: [Row]

        /// A refresh keeps explicit choices only while the reminder and the
        /// information used to judge possible duplicates are still the same.
        public func preserving(_ selection: Set<UUID>, from previous: Review) -> Set<UUID> {
            let prior = Dictionary(uniqueKeysWithValues: previous.rows.map { ($0.id, $0) })
            return Set(rows.compactMap {
                $0.canCopy && selection.contains($0.id) && prior[$0.id] == $0 ? $0.id : nil
            })
        }
    }

    private let database: Database

    public init(database: Database) { self.database = database }

    public func preview(_ reminders: [ReminderCandidate]) throws -> Review {
        try review(reminders, checking: nil)
    }

    private func review(_ reminders: [ReminderCandidate], checking selection: Set<UUID>?) throws -> Review {
        guard reminders.count <= Self.listLimit else {
            throw DaymarkError("Choose a smaller list of up to 10,000 pending reminders.")
        }
        let identifiers = Set(reminders.map(\.id))
        guard identifiers.count == reminders.count else {
            throw DaymarkError("This list contains duplicate identifiers. Refresh it in Reminders and try again.")
        }
        var counts = [String: Int]()
        for reminder in reminders where !reminder.titleIssue {
            counts[captureComparisonKey(reminder.title), default: 0] += 1
        }
        var copied = [UUID: Existing]()
        var matches = [String: [Existing]]()
        for task in try database.all(WorkItem.self) {
            if identifiers.contains(task.id) { copied[task.id] = Existing(task) }
            let key = captureComparisonKey(task.title)
            if counts[key] != nil { matches[key, default: []].append(Existing(task)) }
        }
        let rows = reminders.compactMap { value -> Row? in
            if let selection, !selection.contains(value.id) { return nil }
            if let existing = copied[value.id] { return Row(reminder: value, match: .copied, existing: [existing]) }
            if value.titleIssue { return Row(reminder: value, match: .invalid, existing: []) }
            let key = captureComparisonKey(value.title)
            if let peers = matches[key] { return Row(reminder: value, match: .sameTitle, existing: peers) }
            return Row(reminder: value, match: (counts[key] ?? 0) > 1 ? .repeatedTitle : .new, existing: [])
        }.sorted { a, b in
            let lhs = a.reminder, rhs = b.reminder
            if a.canCopy != b.canCopy { return a.canCopy }
            if lhs.day != rhs.day { return (lhs.day ?? .distantFuture) < (rhs.day ?? .distantFuture) }
            if lhs.minute != rhs.minute { return (lhs.minute ?? 1440) < (rhs.minute ?? 1440) }
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            let order = lhs.title.localizedStandardCompare(rhs.title)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
        return Review(rows: rows)
    }

    @discardableResult
    public func apply(_ review: Review, selected: Set<UUID>, current: [ReminderCandidate],
                      timing: Timing, project: Project?, now: Date = Date()) throws -> Triage.Creation {
        let chosen = review.rows.filter { selected.contains($0.id) && $0.canCopy }
        guard !selected.isEmpty, selected.count <= Self.selectionLimit, chosen.count == selected.count else {
            throw DaymarkError("Choose between 1 and 200 available reminders from the preview.")
        }
        return try database.transaction {
            let guardrail = Triage(database: database)
            if let project {
                guard !project.archived, let latest = try database.get(Project.self, id: project.id),
                      !latest.archived, project.name == latest.name else {
                    throw DaymarkError("The destination project changed. Review your project and try again.")
                }
            }
            let updated = try self.review(current, checking: selected)
            guard updated.preserving(selected, from: review) == selected else {
                throw DaymarkError("A reminder or matching task changed. Refresh the list and review your selection.")
            }
            // Deleting a task can leave references. Do not silently reattach
            // them when a person later copies the same reminder again.
            try guardrail.ensureUnlinked(selected)
            let tasks = chosen.map { $0.task(projectID: project?.id, timing: timing, now: now) }
            for task in tasks.reversed() { try database.storeTask(task) }
            return Triage.Creation(tasks: tasks, newProject: nil)
        }
    }
}
