import XCTest
@testable import DaymarkCore

final class TodayAgendaTests: XCTestCase {
    let calendar = Calendar.current
    var today: Date { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_780_345_678)) }
    func item(_ title: String, at minute: Int? = nil, offset: Int = 0) -> WorkItem {
        var task = WorkItem(title: title)
        task.day = calendar.date(byAdding: .day, value: offset, to: today)
        task.minute = minute
        return task
    }

    func testAcrossMidnightDeadlineAndCarryOverAreNotDoubleCounted() throws {
        let overnight = item("Midnight writing", at: 1430, offset: -1)
        var due = item("Any time")
        due.deadline = today
        var unscheduled = WorkItem(title: "Unassigned")
        unscheduled.deadline = today
        var completed = item("Finished", at: 2)
        completed.completedAt = today
        let atStart = item("Call", at: 10)
        let next = item("Next", at: 45)
        let flexible = item("Reading")
        let later = item("Lunch", at: 725)
        let rows = [overnight, atStart, next, later, due, flexible, unscheduled, completed]
        let report = TodayAgenda(tasks: rows, now: today.addingTimeInterval(10 * 60))
        XCTAssertEqual(report.agenda.map(\.timing), [.now, .now, .next, .due, .due, .flexible, .next])
        XCTAssertEqual(report.agenda.first?.task.id, overnight.id)
        XCTAssertEqual(report.nextStart, 45)
        XCTAssertEqual(report.planned, 6)
        XCTAssertEqual(report.completed, 1)
        XCTAssertEqual(report.unscheduled, 1)
        XCTAssertEqual(report.remainingMinutes, 150)
        let end = TodayAgenda(tasks: rows, now: today.addingTimeInterval(20 * 60))
        XCTAssertEqual(end.agenda.first?.task.id, atStart.id)
        XCTAssertEqual(end.agenda.last?.timing, .earlier)
    }

    func testUndoOfRepeatRejectsNewMilestoneAndStaleReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let db = try Database(url: directory.appendingPathComponent("Undo.sqlite"))
        let triage = Triage(database: db)
        var task = item("Call")
        let original = try db.updateProject(Project(name: "Press"), replacing: nil)
        task.projectID = original.id
        task.repetition = .weekly
        try db.storeTask(task)
        let first = try triage.toggle(task)
        let next = try XCTUnwrap(first.spawned)
        let point = RoadmapMilestone(title: "Confirm", day: today, taskID: next.id)
        try RoadmapService(database: db).save(point, in: original)
        XCTAssertThrowsError(try triage.undo(first))
        XCTAssertEqual(try db.get(WorkItem.self, id: next.id), next)
        let second = try triage.toggle(first.after)
        XCTAssertFalse(second.after.isDone)
        XCTAssertThrowsError(try triage.toggle(first.after))
        try triage.undo(second)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), first.after)
    }
}
