import XCTest
import DaymarkCore

final class ReviewWeekTests: XCTestCase {
    private let today = Calendar.current.startOfDay(for: Date())
    private func day(_ offset: Int) -> Date { Planner().addingDays(offset, to: today) }

    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("review.sqlite"))
    }

    private func session(_ task: WorkItem? = nil, end: Date, seconds: Int) -> FocusSession {
        var row = FocusSession(task: task, minutes: 30, now: end.addingTimeInterval(-Double(seconds)))
        row.finish(at: end)
        return row
    }

    func testReviewRollingDaysRespectInstantsAndCivilDatesAcrossDST() throws {
        for zone in ["Asia/Seoul", "America/New_York"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let planner = Planner(calendar: calendar)
            let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 11)))
            let first = planner.addingDays(-6, to: end)
            let previous = planner.addingDays(-7, to: end)
            var finished = WorkItem(title: "On another day")
            finished.day = first
            finished.completedAt = previous
            var carry = WorkItem(title: "Planned")
            carry.day = first
            var boundary = WorkItem(title: "Boundary")
            boundary.completedAt = first
            var future = WorkItem(title: "Future")
            future.day = planner.addingDays(1, to: end)
            let tasks = [finished, carry, boundary, future]
            let sessions = [session(carry, end: first, seconds: 65), session(end: previous, seconds: 130),
                            session(end: planner.addingDays(1, to: end), seconds: 250),
                            FocusSession(task: carry, minutes: 25, now: first)]
            let result = ReviewWeek(through: end, tasks: tasks, sessions: sessions, reflections: [], calendar: calendar)
            let common = DailyActivity.series(through: end, tasks: tasks, sessions: sessions, calendar: calendar)
            XCTAssertEqual(result.days.map(\.day), common.map(\.day))
            XCTAssertEqual(result.days.map(\.minutes), common.map(\.minutes))
            XCTAssertEqual(result.days.map(\.unfinished), common.map(\.remaining))
            XCTAssertEqual(result.days.map(\.completed), common.map(\.completed))
            XCTAssertEqual(result.days.first?.completed, [boundary])
            XCTAssertEqual(result.days.first?.unfinished, [carry])
            XCTAssertEqual(result.days.first?.sessions, [sessions[0]])
            XCTAssertEqual(result.totals.sessions, 1)
            XCTAssertEqual(result.previous.completed, 1)
            XCTAssertEqual(result.previous.minutes, 2)
            XCTAssertEqual(result.days.last?.minutes, 0)
        }
    }

    func testProjectFilterMatchesEvidenceAndRetainsMissingLinks() throws {
        let project = UUID()
        var task = WorkItem(title: "Photo selects")
        task.projectID = project
        task.day = today
        task.duration = 85
        var finished = WorkItem(title: "Finished")
        finished.projectID = project
        finished.completedAt = day(-1)
        var prior = WorkItem(title: "Prior")
        prior.projectID = project
        prior.completedAt = day(-7)
        var other = WorkItem(title: "No project")
        other.completedAt = today
        let work = [session(task, end: today, seconds: 35), session(task, end: today, seconds: 30),
                    session(finished, end: day(-1), seconds: 58), session(other, end: today, seconds: 30),
                    session(end: today, seconds: 70), session(WorkItem(title: "Deleted"), end: today, seconds: 310),
                    session(task, end: day(-7), seconds: 240)]
        func report(_ group: ReviewGroup?) -> ReviewWeek {
            ReviewWeek(through: today, tasks: [task, finished, prior, other], sessions: work,
                       reflections: [DailyRecord(day: today)], group: group)
        }
        let all = report(nil)
        XCTAssertEqual(all.groups.count, 4)
        XCTAssertEqual(all.groups[.openFocus]?.minutes, 1)
        XCTAssertEqual(all.groups[.unassigned]?.sessions, 1)
        XCTAssertEqual(all.groups[.missingTask]?.minutes, 5)
        XCTAssertEqual(all.totals.reflections, 1)
        let selected = report(.project(project))
        XCTAssertEqual(selected.totals, all.groups[.project(project)])
        XCTAssertEqual(selected.totals.estimatedMinutes, 85)
        XCTAssertEqual(selected.totals.minutes, 1)
        XCTAssertEqual(selected.totals.sessions, 3)
        XCTAssertEqual(selected.previous.completed, 1)
        XCTAssertEqual(selected.previous.minutes, 4)
        XCTAssertEqual(selected.totals.reflections, 0)
        XCTAssertEqual(selected.days.flatMap(\.completed), [finished])
        XCTAssertEqual(selected.days.flatMap(\.unfinished), [task])
        XCTAssertEqual(Set(selected.days.flatMap(\.sessions).map(\.id)), Set(work.prefix(3).map(\.id)))
        XCTAssertEqual(report(.openFocus).days.flatMap(\.sessions), [work[4]])
        XCTAssertEqual(report(.missingTask).days.flatMap(\.sessions), [work[5]])
    }

    func testReviewNoActivityAndManyTasks() {
        let empty = ReviewWeek(through: today, tasks: [], sessions: [], reflections: [])
        XCTAssertEqual(empty.totals, empty.previous)
        XCTAssertEqual(empty.days.count, 7)
        XCTAssertTrue(empty.groups.isEmpty)
        let backlog = (0..<1500).map { i -> WorkItem in
            var task = WorkItem(title: "Overload \(i)")
            task.day = today
            return task
        }
        let loaded = ReviewWeek(through: today, tasks: backlog, sessions: [], reflections: [])
        XCTAssertEqual(loaded.days.last?.unfinished.count, 1500)
        XCTAssertEqual(loaded.totals.estimatedMinutes, 45_000)
        XCTAssertEqual(loaded.groups[.unassigned], loaded.totals)
    }

    func testCarrySelectionClearsClockPreservesDeadlineAndChecksUndo() throws {
        let db = try database()
        var item = WorkItem(title: "Review the prints")
        item.day = today
        item.minute = 900
        item.reminder = 5
        item.deadline = today
        item.duration = 45
        var later = WorkItem(title: "Already there")
        later.day = day(1)
        later.minute = 820
        var skipped = WorkItem(title: "Leave")
        skipped.day = today
        var closed = WorkItem(title: "Done")
        closed.day = today
        closed.completedAt = today
        for task in [item, later, skipped, closed] { try db.storeTask(task) }
        let original = try db.all(WorkItem.self)
        let plan = ReviewCarry(tasks: original, selected: [item.id, later.id, closed.id], destination: day(1))
        XCTAssertEqual(plan.changes.map(\.id), [item.id])
        XCTAssertEqual(plan.estimatedMinutes, 45)
        XCTAssertEqual(plan.timedCount, 1)
        XCTAssertEqual(plan.late, [item.id])
        XCTAssertThrowsError(try plan.apply(to: db, now: today))
        try plan.apply(to: db, confirmingLate: true, now: today)
        let moved = try XCTUnwrap(db.get(WorkItem.self, id: item.id))
        XCTAssertEqual(moved.deadline, today)
        XCTAssertNil(moved.minute)
        XCTAssertEqual(moved.reminder, 5)
        XCTAssertEqual(try db.get(WorkItem.self, id: later.id)?.minute, 820)
        try plan.undo(in: db)
        XCTAssertEqual(try db.get(WorkItem.self, id: item.id)?.minute, 900)
        try plan.apply(to: db, confirmingLate: true, now: today)
        var revised = moved
        revised.title = "Changed after move"
        try db.save(revised)
        XCTAssertThrowsError(try plan.undo(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: item.id), revised)
    }

    func testCarryIsAtomicAndRejectsExpiredPreview() throws {
        let db = try database()
        var first = WorkItem(title: "First")
        first.day = today
        var second = WorkItem(title: "Second")
        second.day = day(-1)
        for task in [first, second] { try db.save(task) }
        let plan = ReviewCarry(tasks: [first, second], selected: [first.id, second.id], destination: day(1))
        XCTAssertThrowsError(try plan.apply(to: db, now: day(2)))
        try db.setCompleted(second.id, done: true)
        XCTAssertThrowsError(try plan.apply(to: db, now: today))
        XCTAssertEqual(try db.get(WorkItem.self, id: first.id)?.day, today)
    }

    func testReflectionConflictGuardsAndTaskCreation() throws {
        let db = try database()
        var original = DailyRecord(day: day(-6))
        original.win = "공유한 사진"
        original.next = " Send captions "
        try original.saveReflection(replacing: nil, in: db, createTask: true, now: today)
        let other = try Database(url: db.url)
        let task = try XCTUnwrap(other.all(WorkItem.self).first)
        XCTAssertEqual(task.day, day(1))
        XCTAssertEqual(task.title, "Send captions")
        XCTAssertThrowsError(try original.saveReflection(replacing: nil, in: other))
        var rewrite = original
        rewrite.win = "Changed from another window"
        XCTAssertThrowsError(try rewrite.saveReflection(replacing: original, in: other, createTask: true, now: today))
        XCTAssertEqual(try db.get(DailyRecord.self, id: original.id), original)
        try rewrite.saveReflection(replacing: original, in: other)
        XCTAssertThrowsError(try original.deleteReflection(in: db))
        XCTAssertThrowsError(try original.saveReflection(replacing: original, in: db))
        XCTAssertEqual(try db.all(DailyRecord.self), [rewrite])
        try rewrite.deleteReflection(in: db)
        XCTAssertTrue(try db.all(DailyRecord.self).isEmpty)
        XCTAssertEqual(try db.all(WorkItem.self), [task])
    }
}
