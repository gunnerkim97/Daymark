import XCTest
@testable import DaymarkCore

final class CoreTests: XCTestCase {
    func storage() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("local.sqlite"))
    }

    func testWidgetLayoutPreservesOrderAndWidthAcrossResize() {
        let trailing = WidgetGrid(width: 930, spans: [2, 1, 1], expandLast: true)
        XCTAssertEqual(trailing.rows.last?.first?.span, 3)
        for width in stride(from: 320, through: 2060, by: 11) {
            for spans in [[2,1,1,1,1,1,1],[2,2,2,1],[1,2,1,1,1],[],[2],[1,1]] {
                let grid = WidgetGrid(width: Double(width), spans: spans)
                XCTAssertEqual(grid.rows.flatMap { $0.map(\.index) }, Array(spans.indices))
                for row in grid.rows {
                    let total = row.map(grid.width(for:)).reduce(0,+) + Double(row.count - 1) * grid.gap
                    XCTAssertLessThanOrEqual(total, Double(width) + 0.0001)
                    XCTAssertTrue(row.allSatisfy { $0.span > 0 && $0.span <= grid.columns })
                }
            }
        }
    }

    func testCaptureShortcutsCanBeInspected() throws {
        let day = try XCTUnwrap(TaskCapture.date("2026-12-14"))
        let parsed = TaskCapture("보고서 검토 tomorrow 09:05 45m #writing +Studio !!", now: day)
        XCTAssertTrue(parsed.parsed)
        XCTAssertEqual(parsed.task.title, "보고서 검토")
        XCTAssertEqual(parsed.projectName, "Studio")
        XCTAssertEqual(parsed.task.tags, ["writing"])
        XCTAssertEqual(parsed.task.minute, 545)
        XCTAssertEqual(parsed.task.duration, 45)
        XCTAssertEqual(parsed.task.priority, 2)
        XCTAssertEqual(parsed.task.day, TaskCapture.date("2026-12-15"))
        XCTAssertEqual(TaskCapture("Call Tom").task.title, "Call Tom")
        XCTAssertEqual(TaskCapture("Today").task.title, "Today")
        XCTAssertEqual(TaskCapture("Discuss 26:93").task.title, "Discuss 26:93")
        XCTAssertNil(TaskCapture.date("2026-02-29"))
        XCTAssertNil(TaskCapture.date("0000-01-15"))
        XCTAssertNil(TaskCapture.date("2027-1--02"))
        XCTAssertNil(TaskCapture.date("2027-+1-02"))
        XCTAssertEqual(TaskCapture("Discuss ratio 1:2").task.title, "Discuss ratio 1:2")
        XCTAssertEqual(TaskCapture("Wake at 9:05").task.minute, 545)
    }

    func testCivilDateStorageAndCompletionInstant() throws {
        var task = WorkItem(title: "Floating")
        task.day = TaskCapture.date("2026-12-15")
        task.deadline = TaskCapture.date("2026-12-18")
        task.completedAt = Date(timeIntervalSince1970: 1234567890)
        let bytes = try Database.encoder().encode(task)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(json["day"] as? String, "2026-12-15")
        XCTAssertEqual(json["deadline"] as? String, "2026-12-18")
        XCTAssertEqual(json["completedAt"] as? String, "2009-02-13T23:31:30Z")
        task.day = nil
        XCTAssertNil(try Database.decoder().decode(WorkItem.self, from: Database.encoder().encode(task)).day)
    }

    func testReminderQueueIgnoresPastTimesAndSortsByFireTime() throws {
        let now = try XCTUnwrap(TaskCapture.date("2026-12-15"))
        let tasks = (0..<100).map { i -> WorkItem in
            var t = WorkItem(title: String(i))
            t.day = now
            t.minute = i + 1
            t.reminder = i == 99 ? 27 : 0
            return t
        }
        let queue = Reminder.queue(tasks, after: now.addingTimeInterval(72 * 60), limit: 2)
        XCTAssertEqual(Set(queue.map(\.title)), ["72","99"])
        XCTAssertEqual(Reminder.queue(tasks, after: now).count, 60)
    }

    func testNestedRollbackAndExternalRefresh() throws {
        let db = try storage()
        let reader = try Database(url: db.url)
        let before = reader.version
        try db.transaction {
            try db.save(WorkItem(title: "keep"))
            XCTAssertThrowsError(try db.transaction {
                try db.save(WorkItem(title: "rollback"))
                throw DaymarkError("Expected failure")
            })
            XCTAssertTrue(try reader.all(WorkItem.self).isEmpty)
        }
        XCTAssertNotEqual(reader.version, before)
        XCTAssertEqual(try reader.all(WorkItem.self).map(\.title), ["keep"])
        let backup = db.url.deletingLastPathComponent().appendingPathComponent("copy.sqlite")
        try reader.backup(to: backup)
        XCTAssertEqual(try Database(url: backup).all(WorkItem.self).map(\.title), ["keep"])
        XCTAssertThrowsError(try reader.backup(to: backup))
    }

    func testReopeningDoesNotMultiplyNextWeekday() throws {
        let db = try storage()
        var t = WorkItem(title: "Report")
        t.day = TaskCapture.date("2026-12-18")
        t.minute = 660
        t.deadline = TaskCapture.date("2026-12-19")
        t.repetition = .weekdays
        t.steps = [Step(title: "Draft")]
        t.steps[0].isDone = true
        try db.storeTask(t)
        let completed = try db.setCompleted(t.id, done: true)
        let id = try XCTUnwrap(completed.nextID)
        try db.setCompleted(t.id, done: false)
        try db.setCompleted(t.id, done: true)
        let rows = try db.all(WorkItem.self)
        XCTAssertEqual(rows.count, 2)
        let next = try XCTUnwrap(rows.first { $0.id == id })
        XCTAssertEqual(next.day, TaskCapture.date("2026-12-21"))
        XCTAssertEqual(next.deadline, TaskCapture.date("2026-12-22"))
        XCTAssertFalse(next.steps[0].isDone)
        XCTAssertFalse(next.isDone)
        XCTAssertEqual(next.minute, 660)
    }

    func testFocusSessionPausesAndStopsAtTimerEnd() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var focus = FocusSession(minutes: 25, now: now)
        focus.pause(at: now.addingTimeInterval(80))
        XCTAssertEqual(focus.remaining(at: now.addingTimeInterval(400)), 1420)
        focus.resume(at: now.addingTimeInterval(400))
        focus.finish(at: now.addingTimeInterval(5000))
        XCTAssertEqual(focus.endedAt, now.addingTimeInterval(1820))
        XCTAssertEqual(focus.accumulated, 1500)
        XCTAssertFalse(focus.active)
        let activity = DailyActivity.series(through: try XCTUnwrap(focus.endedAt), tasks: [], sessions: [focus])
        XCTAssertEqual(activity.last?.minutes, 25)
    }

    func testFollowUpSharesOnlyTheChosenBranchAndCountsUsageByModel() throws {
        let db = try storage()
        var previous: UUID?
        for i in 0...5 {
            var run = AgentRun(title: "Thread", agent: "First", provider: .external, model: "Same model",
                               request: .init(prompt: "Question-\(i)", parentRunID: previous))
            run.status = .completed; run.output = "Answer-\(i)"
            try db.save(run)
            previous = run.id
        }
        var other = AgentRun(title: "Parallel", agent: "Second", provider: .external, model: "Same model")
        other.status = .completed; other.output = "Separate material"
        try db.save(other)
        let service = AgentService(database: db)
        let message = try service.message(for: .init(prompt: "Continue", parentRunID: previous))
        XCTAssertFalse(message.contains("Separate material"))
        XCTAssertFalse(message.contains("Answer-1"))
        XCTAssertTrue(message.contains("Answer-2"))
        XCTAssertTrue(message.contains("Answer-5"))
        let report = AgentUsageReport(runs: try db.all(AgentRun.self))
        XCTAssertEqual(report.byModel.count, 1)
        XCTAssertEqual(report.byConnection.count, 2)
    }
}
