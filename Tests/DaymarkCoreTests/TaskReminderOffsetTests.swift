import XCTest
@testable import DaymarkCore

final class TaskReminderOffsetTests: XCTestCase {
    func testReminderBoundsKeepUntimedOffsetsAndRejectInvalidReplacements() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("reminders.sqlite"))
        var task = WorkItem(title: "Check the train")
        for offset: Int? in [nil, 0, 95, 10_080] {
            task.reminder = offset
            try db.storeTask(task)
            let copy = try XCTUnwrap(db.get(WorkItem.self, id: task.id))
            XCTAssertEqual(copy.reminder, offset)
            XCTAssertTrue(Reminder.queue([copy], after: .distantPast).isEmpty)
        }
        task.day = try XCTUnwrap(TaskCapture.date("2032-09-21"))
        task.minute = 540
        try db.storeTask(task)
        let saved = try XCTUnwrap(db.get(WorkItem.self, id: task.id))
        let start = try XCTUnwrap(saved.start)
        XCTAssertEqual(Reminder.queue([saved], after: .distantPast).first?.fireAt,
                       start.addingTimeInterval(-7 * 86400))
        for offset in [-1, 10_081, Int.max, Int.min] {
            task.reminder = offset
            XCTAssertThrowsError(try db.storeTask(task))
            XCTAssertEqual(try db.get(WorkItem.self, id: task.id), saved)
            XCTAssertTrue(Reminder.queue([task], after: .distantPast).isEmpty)
        }
    }
}
