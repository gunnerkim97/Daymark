import Foundation

/// A carry-over moves only selected unfinished tasks from earlier dates. Keeping
/// the original records lets Planner check all of them again inside one write.
public struct ReviewCarry: Sendable {
    public let changes: [PlannerChange]
    public let late: Set<UUID>
    public let estimatedMinutes: Int
    public let timedCount: Int
    public let destination: Date

    public init(tasks: [WorkItem], selected: Set<UUID>, destination: Date, calendar: Calendar = .current) {
        let planner = Planner(calendar: calendar)
        let target = calendar.startOfDay(for: destination)
        self.destination = target
        changes = tasks.compactMap { task in
            guard selected.contains(task.id), !task.isDone, let day = task.day, day < target else { return nil }
            return PlannerChange(task, day: target, minute: nil)
        }
        estimatedMinutes = changes.reduce(0) { $0 + $1.before.duration }
        timedCount = changes.filter { $0.before.minute != nil }.count
        late = Set(changes.filter { planner.isLate($0.after) }.map(\.id))
    }

    public func apply(to db: Database, confirmingLate: Bool = false, now: Date = Date()) throws {
        guard !changes.isEmpty, destination >= Calendar.current.startOfDay(for: now) else {
            throw DaymarkError("Choose a destination on or after today and select work from an earlier day.")
        }
        guard confirmingLate || late.isEmpty else { throw DaymarkError("Review the tasks that would move past their deadlines.") }
        try Planner().apply(changes, to: db, allowConflicts: true)
    }

    public func undo(in db: Database) throws {
        try Planner().apply(changes.map(\.reversed), to: db, allowConflicts: true)
    }
}

extension DailyRecord {
    /// Check both identity and day, including another window adding the first
    /// reflection while this one is still being written.
    public func saveReflection(replacing original: DailyRecord?, in db: Database,
                               createTask: Bool = false, now: Date = Date()) throws {
        let clean = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || !win.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DaymarkError("Write a highlight or a next step.")
        }
        guard win.utf8.count + next.utf8.count <= 4_194_304 else { throw DaymarkError("Shorten this reflection to fit in the workspace archive.") }
        try db.transaction {
            if let original {
                guard id == original.id, day == original.day, try db.get(Self.self, id: id) == original else {
                    throw DaymarkError("The reflection changed. Copy your edits and reopen it to see the latest version.")
                }
            } else {
                guard try !db.all(Self.self).contains(where: { $0.id == id || $0.day == day }) else {
                    throw DaymarkError("This day already has a reflection. Copy your edits and open it again.")
                }
            }
            if createTask {
                guard !clean.isEmpty, clean.count <= 8192, !clean.contains("\0") else {
                    throw DaymarkError("Use a short next step as your task title.")
                }
                let tomorrow = Planner().addingDays(1, to: now)
                guard try !db.all(WorkItem.self).contains(where: {
                    !$0.isDone && $0.day == tomorrow && $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == clean
                }) else {
                    throw DaymarkError("That task is already planned for tomorrow. Turn off task creation to save just the reflection.")
                }
                var task = WorkItem(title: clean)
                task.day = tomorrow
                try db.storeTask(task)
            }
            try db.save(self)
        }
    }

    public func deleteReflection(in db: Database) throws {
        try db.transaction {
            guard try db.get(Self.self, id: id) == self else {
                throw DaymarkError("The reflection changed. Reopen it to see the latest version.")
            }
            try db.delete(Self.self, id: id)
        }
    }
}
