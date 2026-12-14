import Foundation

/// A review is a snapshot. Applications of a decision and its undo both check
/// that snapshot inside the write transaction, including synthesized repeats.
public struct Triage: Sendable {
    public enum Decision: Equatable, Sendable {
        case schedule(Date, moveDeadline: Bool = false)
        case file
        case complete
    }

    public struct Receipt: Sendable {
        public let before: WorkItem
        public let after: WorkItem
        public let spawned: WorkItem?
    }

    public let database: Database
    public let calendar: Calendar

    public init(database: Database, calendar: Calendar = .current) {
        self.database = database
        self.calendar = calendar
    }

    /// Missed days and deadlines take precedence. Unscheduled items with a
    /// missed deadline only appear once. Stable ordering also works on imports.
    public static func queue(_ tasks: [WorkItem], projectID: UUID? = nil, today: Date = Date(),
                             calendar: Calendar = .current) -> [WorkItem] {
        let start = calendar.startOfDay(for: today)
        var seen = Set<UUID>()
        return tasks.filter { task in
            guard !task.isDone, projectID == nil || task.projectID == projectID else { return false }
            return (task.day == nil || task.isOverdue(asOf: start, calendar: calendar)) && seen.insert(task.id).inserted
        }.sorted { a, b in
            let aLate = a.isOverdue(asOf: start, calendar: calendar)
            let bLate = b.isOverdue(asOf: start, calendar: calendar)
            if aLate != bLate { return aLate }
            if a.deadline != b.deadline { return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture) }
            if a.priority != b.priority { return a.priority > b.priority }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id.uuidString < b.id.uuidString
        }
    }

    /// Assigning a day frees an old time block. The reminder offset stays with
    /// the task for the next time the user picks a clock time.
    public func decide(_ action: Decision, on snapshot: WorkItem, projectID: UUID?, now: Date = Date()) throws -> Receipt {
        try database.transaction {
            let original = try checked(snapshot)
            guard !original.isDone else { throw DaymarkError("This task is already complete.") }
            var item = original
            if projectID != item.projectID, let projectID { try requireProject(projectID) }
            item.projectID = projectID
            switch action {
            case .file:
                guard original.projectID != projectID else {
                    throw DaymarkError("Choose a different project before filing.")
                }
            case .schedule(let day, let moveDeadline):
                let date = calendar.startOfDay(for: day)
                guard date >= calendar.startOfDay(for: now) else {
                    throw DaymarkError("Choose today or a later day.")
                }
                item.day = date
                item.minute = nil
                if moveDeadline, let deadline = item.deadline, deadline < date { item.deadline = date }
            case .complete: break
            }
            if item != original { try database.storeTask(item) }
            if action == .complete { try database.setCompleted(item.id, done: true, at: now, calendar: calendar) }
            guard let saved = try database.get(WorkItem.self, id: item.id) else {
                throw DaymarkError("Couldn’t read the saved task.")
            }
            let spawned = try saved.nextID.flatMap { id in
                original.nextID == nil ? try database.get(WorkItem.self, id: id) : nil
            }
            return Receipt(before: original, after: saved, spawned: spawned)
        }
    }

    /// Give every completion surface the same optimistic checks and undo.
    public func toggle(_ snapshot: WorkItem, now: Date = Date()) throws -> Receipt {
        if !snapshot.isDone {
            return try decide(.complete, on: snapshot, projectID: snapshot.projectID, now: now)
        }
        return try database.transaction {
            let before = try checked(snapshot)
            let after = try database.setCompleted(before.id, done: false, at: now, calendar: calendar)
            return Receipt(before: before, after: after, spawned: nil)
        }
    }

    public func undo(_ receipt: Receipt) throws {
        try database.transaction {
            _ = try checked(receipt.after)
            if let project = receipt.before.projectID, project != receipt.after.projectID {
                try requireProject(project, allowArchived: true)
            }
            if let spawned = receipt.spawned {
                _ = try checked(spawned)
                try ensureUnlinked([spawned.id], allowedRepeats: [receipt.before.id: spawned.id])
                try database.delete(WorkItem.self, id: spawned.id)
            }
            try database.storeTask(receipt.before)
        }
    }

    @discardableResult
    func checked<T: Record>(_ snapshot: T) throws -> T {
        let stored = try database.get(T.self, id: snapshot.id)
        if let stored, stored == snapshot { return stored }
        guard let actual = stored,
              try Database.encoder().encode(actual) == Database.encoder().encode(snapshot) else {
            throw DaymarkError("This item changed elsewhere. Your newer work is safe.")
        }
        return actual
    }

    func requireProject(_ id: UUID, allowArchived: Bool = false) throws {
        guard let project = try database.get(Project.self, id: id), allowArchived || !project.archived else {
            throw DaymarkError("This project is no longer available. Choose an active project.")
        }
    }

    /// Avoid orphaning new work if another client linked a generated task
    /// without changing the task itself.
    func ensureUnlinked(_ ids: Set<UUID>, allowedRepeats: [UUID: UUID] = [:], createdProject: UUID? = nil) throws {
        func linked(_ id: UUID?) -> Bool { id.map(ids.contains) ?? false }
        let hasLink = try database.all(Note.self).contains { note in
            if let createdProject, note.meeting?.preparation?.projectID == createdProject { return true }
            if note.relatedTaskIDs.contains(where: { linked($0) }) { return true }
            if case .tasks(let groups, _) = note.digest {
                return groups.contains { $0.rows.contains { linked($0.taskID) } }
            }
            return false
        }
            || database.all(Project.self).contains { $0.milestones?.contains { linked($0.taskID) } == true }
            || database.all(FocusSession.self).contains { linked($0.taskID) }
            || database.all(ResearchQuestion.self).contains { linked($0.taskID) }
            || database.all(BriefPlan.self).contains { $0.taskIDs.contains(where: ids.contains) }
            || database.all(TaskHandoff.self).contains { linked($0.taskID) }
            || database.all(ListeningRecording.self).contains { $0.clips.contains { linked($0.taskID) } }
            || database.all(BeforeRule.self).contains { rule in
                if let createdProject, rule.projectID == createdProject { return true }
                if case .task(let task) = rule.condition, linked(task) { return true }
                return rule.marks.contains { linked($0.taskID) }
            }
            || database.all(PlanB.self).contains { plan in
                plan.jobs.contains { linked($0.taskID) } ||
                    (plan.reserved + plan.finalBookings).contains { linked($0.taskID) }
            }
            || database.all(ReturnWindow.self).contains { $0.taskIDs.contains(where: ids.contains) }
            || database.all(DispatchPlan.self).contains { trip in
                trip.stops.contains { linked($0.taskID) } || trip.booking?.blocks.contains { linked($0.id) } == true
            }
            || database.all(PaperChecklist.self).contains { $0.slots.contains { linked($0.id) } }
            || database.all(VisualProof.self).contains { $0.issues.contains { linked($0.taskID) } }
            || database.all(WorkerChoice.self).contains { createdProject != nil && $0.projectID == createdProject }
            || database.all(WorkDesk.self).contains { desk in
                guard let ref = desk.start else { return false }
                return (ref.kind == .task && linked(ref.id)) || (ref.kind == .project && ref.id == createdProject)
            }
            || database.all(CanvasBoard.self).contains { board in
                board.references.contains { ($0.kind == .task && linked($0.id)) || ($0.kind == .project && $0.id == createdProject) }
            }
            || database.all(PersonRecord.self).contains { !$0.relatedTasks.isDisjoint(with: ids) }
            || database.all(Routine.self).contains { linked($0.taskID) }
            || database.all(AgentRun.self).contains { linked($0.taskID) }
            || database.all(WorkItem.self).contains { row in
                (linked(row.nextID) && allowedRepeats[row.id] != row.nextID) ||
                    (!ids.contains(row.id) && row.waitsFor.contains(where: ids.contains))
            }
        if hasLink { throw DaymarkError("A generated task or project has new links. Your work was kept.") }
    }
}
