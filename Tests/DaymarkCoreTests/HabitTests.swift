import XCTest
@testable import DaymarkCore

final class HabitTests: XCTestCase {
    private var monday: Date { TaskCapture.date("2026-12-14")! }
    private func day(_ offset: Int) -> Date { Planner().addingDays(offset, to: monday) }
    private func workspace() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("goals.sqlite"))
    }
    func testManualHabitRestAndSkippedDaysDoNotBreakProgress() throws {
        var item = Habit(title: "Read", unit: "pages", goal: .init(from: monday, target: 10,
                          days: [.mon, .wed, .fri]))
        item = try item.recording(day: monday, amount: 10, now: day(7))
        item = try item.recording(day: day(2), amount: 0, skipped: true, now: day(7))
        item = try item.recording(day: day(4), amount: 15, now: day(7))
        item = try item.recording(day: day(7), amount: 7, now: day(7))
        let report = HabitHistory(habits: [item], now: day(7), days: 8)
        let row = try XCTUnwrap(report.due.first)
        XCTAssertEqual(row.days.map(\.state), [.met,.rest,.skipped,.rest,.met,.rest,.rest,.partial])
        XCTAssertEqual(row.streak, 2)
        XCTAssertEqual(row.best, 2)
        XCTAssertEqual(row.opportunities, 3)
        XCTAssertEqual(row.current.fraction, 0.7)
        XCTAssertEqual(report.completed, 0)
        let tomorrow = HabitHistory(habits: [item], now: day(8))
        XCTAssertEqual(tomorrow.rows[0].streak, 0)
        XCTAssertTrue(tomorrow.due.isEmpty)
        XCTAssertThrowsError(try item.recording(day: day(1), amount: 4, now: day(7)))
        XCTAssertThrowsError(try item.recording(day: day(9), amount: 6, now: day(7)))
        XCTAssertThrowsError(try item.recording(day: monday, amount: 7, skipped: true, now: day(7)))
    }
    func testHabitChangingTargetAndPausingPreservesPriorRecords() throws {
        let first = Habit(title: "Practice", goal: .init(from: monday, target: 5))
        var item = try first.recording(day: monday, amount: 5, now: monday)
        item = try item.editing(title: "Repeat", symbol: .book, tint: .green, goal: .init(from: day(1), target: 12))
        item = try item.recording(day: day(1), amount: 5, now: day(1))
        item = try item.editing(title: "Repeat", symbol: .book, tint: .green, goal: .init(from: day(2), target: 12, paused: true))
        let paused = HabitHistory(habits: [item], now: day(3), days: 4)
        XCTAssertEqual(paused.rows[0].days.map(\.state), [.met,.partial,.paused,.paused])
        XCTAssertTrue(paused.due.isEmpty)
        item = try item.editing(title: "Repeat", symbol: .book, tint: .green, goal: .init(from: day(3), target: 7))
        XCTAssertEqual(item.goal(on: monday)?.target, 5)
        XCTAssertEqual(item.goal(on: day(1))?.target, 12)
        XCTAssertEqual(item.logs.first?.amount, 5)
        XCTAssertThrowsError(try item.editing(title: "Invalid", symbol: .book, tint: .teal, goal: .init(from: monday)))
    }
    func testAutomaticHabitsUseTaskTagsAndFinishedWorkOnly() throws {
        var item = WorkItem(title: "Proof")
        item.tags = ["Proof","PROOF"]
        item.completedAt = day(1)
        var other = WorkItem(title: "Unrelated")
        other.completedAt = day(1)
        let completions = Habit(title: "Reviews", measure: .tasks, tag: "proof", goal: .init(from: monday))
        let time = Habit(title: "Focus", measure: .focus, goal: .init(from: monday, target: 25))
        var session = FocusSession(minutes: 25, now: day(1))
        session.finish(at: day(1).addingTimeInterval(1500))
        let open = FocusSession(minutes: 25, now: day(1))
        var rest = FocusSession(breakMinutes: 5, now: day(1))
        rest.finish(at: day(1).addingTimeInterval(300))
        let report = HabitHistory(habits: [time, completions], now: day(1).addingTimeInterval(3600),
                                  tasks: [item,other], sessions: [session,open,rest])
        XCTAssertEqual(report.completed, 2)
        XCTAssertEqual(report.due.first(where: { $0.id == time.id })?.current.amount, 25)
        XCTAssertEqual(report.due.first(where: { $0.id == completions.id })?.current.amount, 1)
        XCTAssertEqual(report.due.first(where: { $0.id == time.id })?.current.recordIDs, [session.id])
        XCTAssertEqual(report.due.first(where: { $0.id == completions.id })?.current.recordIDs, [item.id])
        let off = HabitHistory(habits: [time, completions], now: day(1), tasks: nil, sessions: nil)
        XCTAssertTrue(off.due.isEmpty)
        XCTAssertEqual(off.rows.map(\.current.state), [.unavailable, .unavailable])
        XCTAssertThrowsError(try time.recording(day: monday, amount: 1, now: monday))
    }
    func testHabitVersionsProtectCheckInsAndUndoAcrossConnections() throws {
        let db = try workspace()
        let connection = try Database(url: db.url)
        let service = HabitService(database: db)
        let item = Habit(title: "Read", goal: .init(from: monday))
        try service.replace(nil, with: item)
        let next = try item.recording(day: monday, amount: 1, now: monday)
        try HabitService(database: connection).replace(item, with: next)
        XCTAssertThrowsError(try service.replace(item, with: nil))
        XCTAssertThrowsError(try service.replace(nil, with: item))
        try service.replace(next, with: item)
        XCTAssertEqual(try connection.get(Habit.self, id: item.id), item)
    }
    func testHabitArchivesRetainDatedGoalsAndHistory() throws {
        let db = try workspace()
        let item = try Habit(title: "Read", unit: "pages", goal: .init(from: monday, target: 5))
            .recording(day: monday, amount: 5, now: monday)
        try db.save(item)
        let snapshot = try ArchiveIO.workspace(in: db)
        let local = try workspace()
        let plan = try ArchiveIO.preview(snapshot.data(), format: .json, in: local)
        try plan.merge(sections: [.habits])
        XCTAssertEqual(try local.get(Habit.self, id: item.id), item)
        let file = db.url.deletingLastPathComponent().appendingPathComponent("backup.sqlite")
        _ = try BackupFiles.save(from: db, to: file)
        let restored = try workspace()
        try ArchiveIO.preview(Data(contentsOf: file), format: .sqlite, in: restored).merge()
        XCTAssertEqual(try restored.get(Habit.self, id: item.id), item)
    }
    func testInvalidHabitRulesCannotBeSaved() throws {
        let service = HabitService(database: try workspace())
        for goal in [Habit.Goal(from: monday, target: 0), Habit.Goal(from: monday, days: []),
                     Habit.Goal(from: monday, days: [.wed, .wed]), Habit.Goal(from: monday, target: Int.max)] {
            XCTAssertThrowsError(try service.replace(nil, with: Habit(title: "Read", goal: goal)))
        }
    }
}
