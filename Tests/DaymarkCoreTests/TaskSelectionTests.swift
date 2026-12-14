import XCTest
@testable import DaymarkCore

final class TaskSelectionTests: XCTestCase {
    private func workspace() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("Group.sqlite"))
    }

    private func pair(_ db: Database) throws -> [WorkItem] {
        for title in ["Short", "Long"] {
            var task = WorkItem(title: title)
            task.tags = ["Studio"]
            task.day = Calendar.current.startOfDay(for: Date())
            task.deadline = task.day
            task.minute = 630
            task.repetition = .weekly
            try db.storeTask(task)
        }
        return try db.all(WorkItem.self)
    }

    func testStaleLastRowRollsBackFirstRowAndUndoIsAtomic() throws {
        let db = try workspace()
        let service = Triage(database: db)
        let original = try pair(db)
        var last = original[1]
        last.notes = "Concurrent change"
        try db.save(last)
        XCTAssertThrowsError(try service.change(.priority(3), on: original))
        XCTAssertEqual(try db.get(WorkItem.self, id: original[0].id), original[0])
        let receipt = try service.change(.addTags(["studio", "#urgent", "사진"]), on: [original[0], last])
        XCTAssertEqual(receipt.count, 2)
        XCTAssertEqual(receipt.changes[1].after.tags, ["Studio", "urgent", "사진"])
        try db.save(last)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try db.get(WorkItem.self, id: original[0].id), receipt.changes[0].after)
    }

    func testMultipleRepeatsAndInterveningTaskLinks() throws {
        let db = try workspace()
        let service = Triage(database: db)
        let original = try pair(db)
        let receipt = try service.change(.completed(true), on: original)
        XCTAssertEqual(try db.all(WorkItem.self).count, 4)
        var note = Note(title: "Assignment")
        note.taskID = try XCTUnwrap(receipt.changes.last?.spawned?.id)
        try db.save(note)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try db.all(WorkItem.self).count, 4)
        try db.delete(Note.self, id: note.id)
        try service.undo(receipt)
        XCTAssertEqual(try db.all(WorkItem.self), original)
    }

    func testMovingToInboxAndBackPreservesDeadlines() throws {
        let db = try workspace()
        let service = Triage(database: db)
        let original = try pair(db)
        let receipt = try service.change(.board(.inbox), on: original)
        XCTAssertTrue(receipt.changes.allSatisfy { $0.after.minute == nil && $0.after.day == nil })
        XCTAssertEqual(receipt.changes.first?.after.deadline, original[0].deadline)
        try service.undo(receipt)
        XCTAssertEqual(try db.all(WorkItem.self), original)
        XCTAssertThrowsError(try service.change(.duration(0), on: original))
        XCTAssertThrowsError(try service.change(.project(UUID()), on: original))
        XCTAssertThrowsError(try service.change(.priority(1), on: original + original))
    }
}
