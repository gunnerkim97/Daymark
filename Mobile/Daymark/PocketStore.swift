import SwiftUI

@MainActor final class PocketStore: ObservableObject {
    let database: Database
    @Published private(set) var tasks: [WorkItem] = []
    private(set) var prerequisiteLoop: [WorkItem] = []
    @Published private(set) var projects: [Project] = []
    @Published private(set) var notes: [Note] = []
    @Published private(set) var habits: [Habit] = []
    @Published private(set) var sessions: [FocusSession] = []
    @Published private(set) var journal: [DiaryEntry] = []
    @Published private(set) var now = Date()
    @Published var message: String?
    private var version: Int64 = -1

    init(database: Database) throws {
        self.database = database
        try refresh()
    }

    func tick() {
        let current = Date()
        if current.timeIntervalSince(now) > 30 || !Calendar.current.isDate(current, inSameDayAs: now) { now = current }
        if database.version != version { attempt { try refresh() } }
        if var session = sessions.first(where: { $0.active }), session.remaining(at: current) <= 0 {
            session.finish(at: current)
            attempt { try database.save(session); try refresh() }
        }
    }

    func refresh() throws {
        now = Date()
        let version = database.version
        let snapshot = try database.transaction {
            try (database.all(WorkItem.self), database.all(Project.self), database.all(Note.self),
                 database.all(Habit.self), database.all(DiaryEntry.self), database.all(FocusSession.self))
        }
        tasks = snapshot.0.sorted(by: WorkItem.plannedOrder)
        prerequisiteLoop = TaskDependencies(tasks).firstCycle()
        projects = snapshot.1
        notes = snapshot.2.sorted { $0.updatedAt > $1.updatedAt }
        habits = snapshot.3
        journal = snapshot.4.sorted { $0.dayKey > $1.dayKey }
        sessions = snapshot.5
        self.version = version
    }

    func attempt(_ operation: () throws -> Void) {
        do { try operation() }
        catch { message = error.localizedDescription }
    }

    private func check<T: Record>(_ previous: T?, id: UUID) throws {
        guard try database.get(T.self, id: id) == previous else {
            throw DaymarkError("This item changed on another device. Reopen it to see the latest version.")
        }
    }

    func saveTask(_ item: WorkItem, replacing previous: WorkItem?) throws {
        try database.transaction {
            try check(previous, id: item.id)
            // Tasks can be shared before, or without, their projects. Preserve
            // an unresolved link on edit. A new choice must exist locally.
            if let project = item.projectID, project != previous?.projectID,
               try database.get(Project.self, id: project) == nil {
                throw DaymarkError("Choose an available project.")
            }
            try database.storeTask(item)
        }
        try refresh()
    }

    func saveProject(_ item: Project, replacing previous: Project?) throws {
        try database.transaction {
            try check(previous, id: item.id)
            guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DaymarkError("Give this project a name.") }
            try RoadmapMilestone.validate(item.milestones ?? [])
            try database.save(item)
        }
        try refresh()
    }

    func deleteTask(_ item: WorkItem) throws {
        try database.transaction {
            try check(item, id: item.id)
            let all = try database.all(WorkItem.self)
            guard !all.contains(where: { $0.waitsFor.contains(item.id) || $0.nextID == item.id }),
                  !databaseLinked(item: item, notes: try database.all(Note.self), projects: try database.all(Project.self))
            else { throw DaymarkError("Another record links to this task. Remove the link or mark the task done.") }
            try database.delete(WorkItem.self, id: item.id)
        }
        try refresh()
    }

    private func databaseLinked(item: WorkItem, notes: [Note], projects: [Project]) -> Bool {
        notes.contains { $0.relatedTaskIDs.contains(item.id) } ||
            projects.contains { $0.milestones?.contains { $0.taskID == item.id } == true }
    }

    func toggle(_ task: WorkItem) {
        attempt {
            try database.transaction {
                try check(task, id: task.id)
                try database.setCompleted(task.id, done: !task.isDone)
            }
            try refresh()
        }
    }

    func saveNote(_ note: Note, replacing previous: Note?) throws {
        try database.transaction {
            try check(previous, id: note.id)
            guard previous?.decision == nil, previous?.digest == nil, previous?.meeting == nil else {
                throw DaymarkError("Edit structured notes on the Mac to keep their history intact.")
            }
            var updated = note
            updated.updatedAt = Date()
            try database.save(updated)
        }
        try refresh()
    }

    func amount(_ habit: Habit, on day: Date) -> Int {
        HabitHistory(habits: [habit], now: day, days: 1, tasks: tasks, sessions: sessions)
            .rows.first?.current.amount ?? 0
    }

    func record(_ habit: Habit, count: Int) {
        attempt {
            let updated = try habit.recording(day: Date(), amount: count)
            try HabitService(database: database).replace(habit, with: updated)
            try refresh()
        }
    }
}

#if DEBUG
extension PocketStore {
    static func sample(_ db: Database) throws {
        let project = Project(name: "Field journal")
        try db.save(project)
        let today = Calendar.current.startOfDay(for: Date())
        for (i, title) in ["Edit the riverside interview", "Sketch the opening spread", "Walk the north bank", "Send a proof to Mina"].enumerated() {
            var task = WorkItem(title: title)
            task.day = today
            task.duration = [50, 40, 25, 15][i]
            task.priority = i == 1 ? 2 : 0
            task.minute = [610, 810, 1000, nil][i]
            task.projectID = project.id
            task.tags = i == 2 ? ["fieldwork"] : ["journal"]
            if i == 1 { task.steps = [Step(title: "Pick two frames"), Step(title: "Place the caption")] }
            try db.storeTask(task)
            if i == 0 { try db.setCompleted(task.id, done: true) }
            if i == 2 {
                var note = Note(title: "North bank walk", body: "Meet at the station exit by the garden. Bring the 35 mm lens and a spare notebook.")
                note.taskID = task.id
                note.tags = ["fieldwork"]
                try db.save(note)
            }
        }
        try db.save(Note(title: "Opening spread", body: "Lead with the row of houses just before the bend."))
        let start = Planner().addingDays(-7, to: today)
        for title in ["Morning pages", "Read ten pages", "Take a walk"] {
            var habit = Habit(title: title, goal: .init(from: start))
            for i in 0..<7 where i != 2 && (i > 0 || title == "Morning pages") {
                habit = try habit.recording(day: Planner().addingDays(-i, to: today), amount: 1)
            }
            try db.save(habit)
        }
    }
}
#endif
