import Foundation
import DaymarkCore

/// Use a disposable workspace. This measures specific local operations, not
/// frame rates or launch time, and deliberately excludes the network.
@main
struct Bench {
    static func main() async throws {
        let count = min(100_000, max(10, Int(CommandLine.arguments.dropFirst().first ?? "10000") ?? 10_000))
        if CommandLine.arguments.dropFirst(2).first == "search" {
            await WorkspaceSearchBench.run(count)
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DaymarkBench-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("Fixture.sqlite"))
        let other = try Database(url: db.url)
        let now = Date()
        let planner = Planner()
        let groups = (1...24).map { Project(name: "Studio \($0)") }
        print("Synthetic records: \(count) tasks, \(count / 2) notes, \(groups.count) projects.")
        try measure("Create records") {
            try db.transaction {
                for project in groups { try db.save(project) }
                for i in 0..<count {
                    var task = WorkItem(title: "Check images for the print run \(i)")
                    task.notes = String(repeating: "Ask the printer for page proofs. ", count: i % 8)
                    task.projectID = groups[i % groups.count].id
                    task.priority = i % 4
                    task.tags = ["tag\(i % 16)", "editorial"]
                    task.duration = 15 + i % 120
                    if i % 4 != 1 { task.day = planner.addingDays((i % 63) - 39, to: now) }
                    if i % 3 == 0, task.day != nil { task.minute = 480 + (i % 540) }
                    if i % 7 == 0 { task.steps = [Step(title: "진행 상태 확인"), Step(title: "Compare with prior run")] }
                    if i % 5 != 0 && i % 7 != 0 { task.completedAt = now }
                    try db.save(task)
                    if i % 2 == 0 {
                        var note = Note(title: "Production note \(i)", body: String(repeating: "Field tests at the print shop. ", count: 35))
                        note.taskID = task.id
                        note.tags = task.tags
                        try db.save(note)
                    }
                }
            }
        }
        let all = try measure("Read all tasks and notes") {
            (try db.all(WorkItem.self), try db.all(Note.self))
        }
        let agenda = measure("Build today's agenda", times: 12) { TodayAgenda(tasks: all.0, now: now) }
        let summary = measure("Build project widget", times: 12) { RoadmapSummary.make(projects: groups, tasks: all.0, now: now) }
        precondition(summary.reduce(0) { $0 + $1.count } == count)
        let roadmap = measure("Build project timeline", times: 12) { RoadmapIndex(projects: groups, tasks: all.0) }
        print("Rows in today's agenda \(agenda.agenda.count), projects \(roadmap.projects.count).")
        var work = all.0[count / 3]
        var resultCount = 0
        try measure("One external task change and full refresh", times: 5) {
            work.title += "!"
            try other.save(work)
            let tasks = try db.all(WorkItem.self)
            let notes = try db.all(Note.self)
            precondition(tasks.first?.title == work.title)
            resultCount = tasks.count + notes.count
        }
        #if INCREMENTAL
        var tasks = try db.snapshot(WorkItem.self)
        var notes = try db.snapshot(Note.self)
        try measure("One external task change and incremental refresh", times: 12) {
            work.title += "!"
            try other.save(work)
            tasks = try db.snapshot(WorkItem.self, updating: tasks)
            notes = try db.snapshot(Note.self, updating: notes)
            precondition(tasks.items.first?.title == work.title)
            precondition(tasks.items.count + notes.items.count == resultCount)
        }
        #endif
        print("Retained \(resultCount) records.")
    }

    @discardableResult static func measure<T>(_ label: String, times: Int = 1, _ body: () throws -> T) rethrows -> T {
        var values = [Double]()
        var result: T!
        for _ in 0..<times {
            let start = DispatchTime.now().uptimeNanoseconds
            result = try body()
            values.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let median = values.sorted()[values.count / 2]
        print(label + ": " + String(format: "%.2f ms", median) + (times > 1 ? " (median of \(times))" : ""))
        fflush(stdout)
        return result
    }
}
