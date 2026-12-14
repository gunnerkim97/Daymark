import XCTest
@testable import DaymarkCore

final class TaskProgressTests: XCTestCase {
    private func database() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("board.sqlite"))
    }

    func testProgressIsIndependentOfDatesAndOldTasksDefaultToTodo() throws {
        let db = try database()
        let service = Triage(database: db)
        var task = WorkItem(title: "Print samples")
        task.day = TaskCapture.date("2027-06-08")
        task.deadline = TaskCapture.date("2027-06-10")
        task.minute = 740
        task.reminder = 15
        XCTAssertNil(task.stage)
        let data = try Database.encoder().encode(task)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"stage\""))
        try db.storeTask(task)
        let change = try service.change(.progress(.doing), on: [task])
        let reopened = try Database(url: db.url)
        let updated = try XCTUnwrap(reopened.get(WorkItem.self, id: task.id))
        XCTAssertEqual(updated.progress, .doing)
        XCTAssertEqual(updated.day, task.day)
        XCTAssertEqual(updated.minute, task.minute)
        XCTAssertEqual(updated.deadline, task.deadline)
        XCTAssertEqual(updated.reminder, task.reminder)
        let complete = try service.toggle(updated)
        XCTAssertEqual(complete.after.progressKey, "done")
        let reopenedTask = try service.toggle(complete.after)
        XCTAssertEqual(reopenedTask.after.progress, .doing)
        try service.undo(change)
        let restored = try XCTUnwrap(reopened.get(WorkItem.self, id: task.id))
        XCTAssertEqual(restored.progress, .todo)
        XCTAssertNil(restored.stage)
    }

    func testHoldsDoNotSuggestOrReleaseReservedTime() throws {
        let day = TaskCapture.date("2027-03-04")!
        var frozen = WorkItem(title: "Waiting for ink")
        frozen.progress = .hold
        frozen.day = day
        frozen.deadline = day
        var busy = WorkItem(title: "Paid reservation")
        busy.progress = .hold
        busy.day = day
        busy.minute = 540
        busy.duration = 60
        let next = WorkItem(title: "Pick up prints")
        let items = [frozen,busy,next]
        let options = PlannerRequest(day: day, now: day)
        let plan = Planner().preview(tasks: items, request: options)
        XCTAssertEqual(plan.changes.map(\.after.id), [next.id])
        XCTAssertEqual(plan.changes.first?.after.minute, 600)
        let manual = Planner().opening(for: frozen, tasks: items, request: options)
        XCTAssertEqual(manual.changes.first?.after.id, frozen.id)
        XCTAssertEqual(manual.changes.first?.after.progress, .hold)
        let fit = try TaskFit.preview(tasks: items, projects: [], options: .init(request: options))
        XCTAssertEqual(fit.suggestions.map(\.id), [next.id])
        let brief = BriefSnapshot(day: day, plan: nil, tasks: items, projects: [], agents: [], routines: [], now: day)
        XCTAssertTrue(brief.pending.contains { $0.source == frozen.id })
        XCTAssertEqual(brief.suggestions.map(\.id), [next.id])
    }

    func testStageViewsAndGuardedBulkChanges() throws {
        let db = try database()
        let service = Triage(database: db)
        let a = WorkItem(title: "A")
        var b = WorkItem(title: "B")
        b.progress = .doing
        try db.storeTask(a)
        try db.storeTask(b)
        let receipt = try service.change(.progress(.hold), on: [a,b])
        var hold = TaskViewRule(name: "Paused")
        hold.state = .hold
        let rows = try db.all(WorkItem.self)
        XCTAssertEqual(hold.filter(rows, projects: []).count, 2)
        var current = try XCTUnwrap(db.get(WorkItem.self, id: a.id))
        current.notes = "Newer edit"
        try db.storeTask(current)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try db.get(WorkItem.self, id: b.id)?.progress, .hold)
        let done = try service.change(.completed(true), on: [current])
        XCTAssertTrue(hold.filter(done.changes.map(\.after), projects: []).isEmpty)
        let reopened = try service.change(.progress(.doing), on: done.changes.map(\.after))
        XCTAssertEqual(reopened.changes.first?.after.progressKey, "doing")
        try service.undo(reopened)
        XCTAssertEqual(try db.get(WorkItem.self, id: a.id)?.progressKey, "done")
    }

    func testRepeatStartsIndependentlyAndUndoRemovesOnlyItsCopy() throws {
        let db = try database()
        var item = WorkItem(title: "Read")
        item.day = TaskCapture.date("2027-04-20")
        item.repetition = .daily
        item.progress = .doing
        try db.storeTask(item)
        let triage = Triage(database: db)
        let receipt = try triage.change(.completed(true), on: [item])
        let spawned = try XCTUnwrap(receipt.changes.first?.spawned)
        XCTAssertEqual(spawned.progressKey, "todo")
        try triage.undo(receipt)
        XCTAssertNil(try db.get(WorkItem.self, id: spawned.id))
        XCTAssertEqual(try db.get(WorkItem.self, id: item.id)?.progressKey, "doing")
    }
}
