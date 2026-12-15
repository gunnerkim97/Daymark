#if DEBUG
import Foundation

@MainActor
enum PocketFindTimeChecks {
    static func run(root: URL, passed: (String) -> Void) throws {
        let database = try Database(url: root.appendingPathComponent("FindTime.sqlite"))
        let peer = try Database(url: database.url)
        let planner = Planner()
        let day = planner.addingDays(3, to: Date())
        let request = PlannerRequest(day: day, start: 540, end: 1020, gap: 10)
        var project = Project(name: "Morning edition")
        try database.save(project)
        var first = WorkItem(title: "Receive corrections")
        first.day = day
        first.minute = 535
        first.duration = 21
        try database.storeTask(first)
        var target = WorkItem(title: "교정본 확인")
        target.day = day
        target.deadline = day
        target.projectID = project.id
        target.waitsFor = [first.id]
        target.steps = [Step(title: "Check figures")]
        target.reminder = 5
        target.duration = 45
        try database.storeTask(target)
        var last = WorkItem(title: "Send to the printer")
        last.day = day
        last.minute = 635
        last.waitsFor = [target.id]
        try database.storeTask(last)

        let store = try PocketStore(database: database)
        func check(_ condition: Bool, _ name: String) throws {
            if !condition { throw DaymarkError("Find time failed at \(name)") }
        }
        func choice() throws -> PocketTimeChoice {
            guard let task = store.tasks.first(where: { $0.id == target.id }),
                  let project = store.projects.first,
                  let report = try? TimeOptions(task: task, tasks: store.tasks, request: request),
                  let opening = report.first?.openings.first else {
                throw DaymarkError("Expected a free interval in the mobile schedule.")
            }
            return PocketTimeChoice(task: task, project: project, request: request, opening: opening)
        }
        let initial = try choice()
        try check(initial.opening.starts == 566...580 && initial.opening.suggested == 570, "gap and dependency bounds")
        try check(try peer.get(WorkItem.self, id: target.id)?.minute == nil, "preview is read only")
        passed("Find time respects linked work and both gaps without writing")

        func rejects(_ label: String, now: Date? = nil) throws {
            do { try initial.book(in: database, minute: 570, now: now) }
            catch is DaymarkError { return }
            throw DaymarkError("Find time accepted \(label)")
        }
        var collision = WorkItem(title: "Local copy from another peer")
        collision.day = day
        collision.minute = 615
        collision.duration = 5
        try peer.storeTask(collision)
        try rejects("a gap shortened by another writer")
        collision.minute = 585
        try peer.storeTask(collision)
        try rejects("an overlap added by another writer")
        try peer.delete(WorkItem.self, id: collision.id)
        try rejects("a past start", now: planner.date(on: day, minute: 571))
        project.archived = true
        try peer.save(project)
        try rejects("an archived project")
        project.archived = false
        try peer.save(project)
        target.title = "다시 확인"
        try peer.storeTask(target)
        try rejects("a newer title")
        try check(try peer.get(WorkItem.self, id: target.id)?.title == target.title, "newer title preserved")
        passed("Find time rejects changed gaps, overlaps, elapsed starts, archives and remote edits")

        try store.refresh()
        let revised = try choice()
        try store.reserveTime(revised, minute: revised.opening.starts.upperBound)
        let expected = PlannerChange(revised.task, day: day, minute: 580).after
        try check(try peer.get(WorkItem.self, id: target.id) == expected, "preserve links, duration and reminder")
        try check(store.tasks.contains(expected), "visible booking")
        passed("Find time saves only the reviewed minute and preserves the task after reopening")

        var undated = WorkItem(title: "Untimed work")
        undated.duration = 45
        var overnight = WorkItem(title: "Overnight")
        overnight.day = planner.addingDays(-1, to: day)
        overnight.minute = 1425
        overnight.duration = 35
        overnight.completedAt = Date()
        let early = PlannerRequest(day: day, start: 0, end: 65)
        let exact = try TimeOptions(task: undated, tasks: [overnight], request: early)
        try check(exact.first?.openings.first?.starts == 20...20, "spillover and exact fit")
        undated.deadline = overnight.day
        try check(try TimeOptions(task: undated, tasks: [], request: early).first == nil, "deadline")
        undated.deadline = nil
        undated.repetition = .weekly
        undated.recurrence = Recurrence(until: overnight.day)
        try check(try TimeOptions(task: undated, tasks: [], request: early).first == nil, "repeat limit")
        passed("Find time keeps overnight work occupied and checks deadlines and repeat limits")
    }
}
#endif
