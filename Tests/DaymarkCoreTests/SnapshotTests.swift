import XCTest
@testable import DaymarkCore

final class SnapshotTests: XCTestCase {
    func workspace() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("Fixture.sqlite"))
    }

    func testIncrementalRefreshSkipsUntouchedBodiesAndSeesDeletes() throws {
        let db = try workspace()
        let other = try Database(url: db.url)
        var tasks = (0..<1000).map { WorkItem(title: "Test \($0)") }
        try db.transaction { for task in tasks { try db.save(task) } }
        let base = try db.snapshot(WorkItem.self)
        XCTAssertEqual(base.decodedCount, tasks.count)
        XCTAssertEqual(try db.all(WorkItem.self), base.items)
        try other.save(Note(title: "Unrelated"))
        let reused = try db.snapshot(WorkItem.self, updating: base)
        XCTAssertEqual(reused.decodedCount, 0)
        XCTAssertEqual(reused.items, base.items)
        try other.delete(WorkItem.self, id: tasks[27].id)
        let deleted = try db.snapshot(WorkItem.self, updating: reused)
        XCTAssertEqual(deleted.decodedCount, 0)
        XCTAssertEqual(try db.all(WorkItem.self), deleted.items)
        try other.transaction {
            for i in [0, 498, 999] {
                tasks[i].notes = "Published"
                try other.save(tasks[i])
            }
            try other.delete(WorkItem.self, id: tasks[104].id)
            try other.save(WorkItem(title: "New"))
        }
        let latest = try db.snapshot(WorkItem.self, updating: deleted)
        XCTAssertEqual(latest.decodedCount, 4)
        XCTAssertEqual(try db.all(WorkItem.self), latest.items)
        XCTAssertEqual(latest.items.first?.title, "New")
        let fromOlder = try db.snapshot(WorkItem.self, updating: base)
        XCTAssertEqual(latest.items, fromOlder.items)
        XCTAssertEqual(try other.snapshot(WorkItem.self, updating: latest).decodedCount, latest.items.count)
    }

    func testNoStaleSequenceReuseAfterRollbackOrWorkspaceSwitch() throws {
        let db = try workspace()
        let second = try workspace()
        try db.save(WorkItem(title: "One"))
        let before = try db.snapshot(WorkItem.self)
        var leaked: RecordSnapshot<WorkItem>?
        XCTAssertThrowsError(try db.transaction {
            try db.save(WorkItem(title: "Rolled back"))
            leaked = try db.snapshot(WorkItem.self, updating: before)
            throw DaymarkError("Test a rollback")
        } as Void)
        try db.save(WorkItem(title: "New after rollback"))
        let result = try db.snapshot(WorkItem.self, updating: leaked)
        XCTAssertEqual(result.items.first?.title, "New after rollback")
        XCTAssertEqual(result.decodedCount, 2)
        try second.save(WorkItem(title: "A different workspace"))
        let switched = try second.snapshot(WorkItem.self, updating: before)
        XCTAssertEqual(switched.items.first?.title, "A different workspace")
        for task in result.items { try db.delete(WorkItem.self, id: task.id) }
        XCTAssertTrue(try db.snapshot(WorkItem.self, updating: result).items.isEmpty)
    }
}
