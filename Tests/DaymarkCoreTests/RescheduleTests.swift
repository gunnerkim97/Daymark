import XCTest
@testable import DaymarkCore

final class RescheduleTests: XCTestCase {
    private let planner = Planner()
    private var day: Date { TaskCapture.date("2027-01-04")! }
    private func clock(_ minute: Int, day date: Date? = nil) -> Date {
        planner.date(on: date ?? day, minute: minute)!
    }
    private func item(_ title: String, at minute: Int?, duration: Int = 30, on date: Date? = nil) -> WorkItem {
        var task = WorkItem(title: title)
        task.createdAt = day
        task.day = date ?? day
        task.minute = minute
        task.duration = duration
        return task
    }
    private func database(_ tasks: [WorkItem]) throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("replan.sqlite"))
        for task in tasks { try db.storeTask(task) }
        return db
    }
    private func busy(_ start: Int, _ end: Int) -> [WorkItem] {
        CalendarBusySpan(key: "private", title: "Not a task", start: clock(start), end: clock(end))
            .blocks(in: DateInterval(start: day, end: planner.addingDays(1, to: day)), showTitles: true)
    }

    func testInterruptionPreservesUnrelatedWorkAndCurrentBlock() throws {
        let missed = item("촬영", at: 540)
        let running = item("Continue writing", at: 615, duration: 45)
        let delayed = item("Check request", at: 675, duration: 15)
        let fixed = item("Lunch", at: 720, duration: 60)
        var done = item("Done", at: 570)
        done.completedAt = clock(600)
        let flexible = item("Flexible", at: nil)
        let options = Reschedule.Options(day: day, resume: 700, gap: 5)
        let result = try Reschedule.preview(options, tasks: [missed, running, delayed, fixed, done, flexible], now: clock(630))
        XCTAssertEqual(result.rows.map(\.id), [missed.id, running.id, delayed.id])
        XCTAssertEqual(result.rows.map(\.state), [.move, .excluded, .move])
        XCTAssertEqual(result.rows.map(\.causes), [[.missed], [.inProgress], [.interrupted]])
        XCTAssertEqual(result.changes.map(\.after.minute), [795, 840])
        XCTAssertEqual(result.movedMinutes, 45)
        var explicit = options
        explicit.selection = [running.id]
        let revised = try Reschedule.preview(explicit, tasks: [running, fixed], now: clock(630))
        XCTAssertEqual(revised.changes.first?.after.minute, 795)
        XCTAssertEqual(revised.changes.first?.after.duration, 45)
    }

    func testKeepUrgentOriginalPartnerAndMoveSelectedOverlapOnly() throws {
        var anchor = item("Priority", at: 605)
        anchor.priority = 3
        let other = item("Other", at: 610)
        var options = Reschedule.Options(day: day, gap: 5)
        let now = clock(480)
        let original = try Reschedule.preview(options, tasks: [other, anchor], now: now)
        XCTAssertEqual(original.rows.map(\.state), [.retained, .move])
        XCTAssertEqual(original.changes.first?.id, other.id)
        XCTAssertEqual(original.changes.first?.after.minute, 645)
        XCTAssertEqual(try Reschedule.preview(options, tasks: [anchor, other], now: now).digest, original.digest)
        options.selection = [anchor.id]
        let custom = try Reschedule.preview(options, tasks: [anchor, other], now: now)
        XCTAssertEqual(custom.rows.map(\.state), [.move, .excluded])
        XCTAssertEqual(custom.changes.first?.id, anchor.id)
        XCTAssertEqual(custom.changes.first?.after.minute, 645)
        options.selection = []
        XCTAssertEqual(try Reschedule.preview(options, tasks: [other, anchor], now: now).changes.count, 0)
        options.selection = [anchor.id, anchor.id]
        XCTAssertThrowsError(try Reschedule.preview(options, tasks: [anchor, other], now: now))
        options.selection = [UUID()]
        XCTAssertThrowsError(try Reschedule.preview(options, tasks: [anchor, other], now: now))
    }

    func testFailedPlacementReinstatesOriginalAndRechecksOthers() throws {
        let short = item("Short", at: 540, duration: 30)
        var long = item("Needs two hours", at: 675, duration: 120)
        long.deadline = day
        let tasks = [short, long]
        var options = Reschedule.Options(day: day, resume: 690, end: 750)
        let result = try Reschedule.preview(options, tasks: tasks, now: clock(610))
        XCTAssertEqual(result.deferredCount, 2)
        XCTAssertTrue(result.changes.isEmpty)
        options.days = 2
        let extended = try Reschedule.preview(options, tasks: tasks, now: clock(610))
        XCTAssertEqual(extended.changes.first?.after.day, planner.addingDays(1, to: day))
        XCTAssertEqual(extended.changes.first?.after.minute, 540)
        XCTAssertEqual(extended.changes.first?.id, short.id)
        XCTAssertTrue(extended.rows.last?.explanation?.contains("deadline") == true)
    }

    func testMidnightGapsAndCrossDayConflicts() throws {
        let tomorrow = planner.addingDays(1, to: day)
        let overnight = item("Overnight", at: 1400, duration: 90)
        let following = item("Fixed", at: 10, duration: 30, on: tomorrow)
        let options = Reschedule.Options(day: day, days: 2, start: 0, end: 1440, gap: 12)
        let result = try Reschedule.preview(options, tasks: [overnight, following], now: clock(960))
        XCTAssertTrue(result.rows.first?.causes.contains(.overlap) == true)
        XCTAssertEqual(result.changes.first?.after.day, tomorrow)
        XCTAssertEqual(result.changes.first?.after.minute, 60)
        let previous = item("Spillover", at: 1410, duration: 42, on: planner.addingDays(-1, to: day))
        let wrongDay = try Reschedule.preview(options, tasks: [previous], now: clock(610))
        XCTAssertEqual(wrongDay.rows.count, 0)
        var tomorrowOnly = options
        tomorrowOnly.resume = 1440
        let todayTask = item("Late", at: 600)
        let beforeMidnight = item("End", at: 1410)
        let next = try Reschedule.preview(tomorrowOnly, tasks: [todayTask, beforeMidnight], now: clock(630))
        XCTAssertTrue(next.changes.allSatisfy { $0.after.day == tomorrow })
    }

    func testBreakCalendarAndDaysOffCombineWithReturnTime() throws {
        let task = item("Task", at: 540)
        var hours = WorkHours()
        hours.week[1].breaks = [.init(start: 720, end: 790)]
        let events = busy(655, 720)
        let result = try Reschedule.preview(.init(day: day, gap: 10), tasks: [task], workHours: hours,
                                            calendarBlocks: events, now: clock(630))
        XCTAssertEqual(result.changes.first?.after.minute, 795)
        let duringBreak = item("Break", at: 750)
        let conflict = try Reschedule.preview(.init(day: day), tasks: [duringBreak], workHours: hours, now: clock(630))
        XCTAssertEqual(conflict.rows.first?.causes, [.onBreak])
        hours.exceptions = [.init(date: day, hours: .init(working: false))]
        let away = try Reschedule.preview(.init(day: day, days: 2), tasks: [task], workHours: hours, now: clock(630))
        XCTAssertEqual(away.changes.first?.after.day, planner.addingDays(1, to: day))
        XCTAssertThrowsError(try Reschedule.preview(.init(day: day), tasks: [], calendarBlocks: [task], now: clock(630)))
    }

    func testOrderAndDeferredDownstreamReservation() throws {
        let first = item("Brief", at: 540)
        var second = item("Send", at: 570)
        second.waitsFor = [first.id]
        second.priority = 3
        let options = Reschedule.Options(day: day, gap: 5)
        let result = try Reschedule.preview(options, tasks: [second, first], now: clock(660))
        XCTAssertEqual(result.changes.map(\.after.minute), [660, 705])
        let single = try Reschedule.preview(.init(day: day, selection: [first.id]), tasks: [first, second], now: clock(660))
        XCTAssertTrue(single.changes.isEmpty)
        XCTAssertEqual(single.rows.first?.state, .deferred)
        let tooShort = try Reschedule.preview(.init(day: day, end: 706), tasks: [first, second], now: clock(660))
        XCTAssertTrue(tooShort.changes.isEmpty)
        XCTAssertEqual(tooShort.deferredCount, 2)
        second.waitsFor = [UUID()]
        let missing = try Reschedule.preview(options, tasks: [second], now: clock(660))
        XCTAssertTrue(missing.rows.first?.explanation?.contains("missing") == true)
    }

    func testPastWindowUsesTodayAndProtectsArchivedFocusAndDeadline() throws {
        let past = planner.addingDays(-1, to: day)
        var old = Project(name: "Archive")
        old.archived = true
        var archived = item("Archived", at: 540, on: past)
        archived.projectID = old.id
        let active = item("Timing", at: 600, on: past)
        let focus = FocusSession(task: active, minutes: 25, now: clock(629))
        var late = item("Late", at: 660, on: past)
        late.deadline = past
        let movable = item("Free", at: 720, on: past)
        let result = try Reschedule.preview(.init(day: past), tasks: [archived, active, late, movable],
                                            projects: [old], sessions: [focus], now: clock(630).addingTimeInterval(5))
        XCTAssertEqual(result.firstDay, day)
        XCTAssertEqual(result.rows.map(\.state), [.protected, .protected, .deferred, .move])
        XCTAssertEqual(result.changes.first?.id, movable.id)
        XCTAssertEqual(result.changes.first?.after.minute, 645)
    }

    func testChangedDaySelectionHoursClockOrBusyBlockPreventCommit() throws {
        let task = item("Review", at: 540)
        let other = item("Send", at: 570)
        let db = try database([task, other])
        let options = Reschedule.Options(day: day)
        let now = clock(630)
        let preview = try Reschedule.preview(options, in: db, now: now)
        var input = options
        input.selection = [task.id]
        XCTAssertThrowsError(try Reschedule.apply(input, digest: preview.digest, in: db, now: now))
        XCTAssertThrowsError(try Reschedule.apply(options, digest: preview.digest, in: db, now: clock(650)))
        XCTAssertThrowsError(try Reschedule.apply(options, digest: preview.digest, in: db, calendarBlocks: busy(630, 650), now: now))
        let hours = WorkHours()
        try hours.save(replacing: nil, in: db)
        XCTAssertThrowsError(try Reschedule.apply(options, digest: preview.digest, in: db, now: now))
        let withHours = try Reschedule.preview(options, in: db, now: now)
        var revised = other
        revised.notes = "New notes"
        try db.storeTask(revised)
        XCTAssertThrowsError(try Reschedule.apply(options, digest: withHours.digest, in: db, now: now))
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), task)
        XCTAssertEqual(try db.get(WorkItem.self, id: other.id), revised)
    }

    func testReviewedReplanSurvivesReopenAndUndoRestoresOverlap() throws {
        let a = item("A", at: 540)
        let b = item("B", at: 550)
        let db = try database([a, b])
        let options = Reschedule.Options(day: day, selection: [b.id])
        let now = clock(480)
        let preview = try Reschedule.preview(options, in: db, now: now)
        let result = try Reschedule.apply(options, digest: preview.digest, in: db, now: now)
        let reopened = try Database(url: db.url)
        XCTAssertEqual(try reopened.get(WorkItem.self, id: b.id)?.minute, 570)
        XCTAssertThrowsError(try Reschedule.apply(options, digest: preview.digest, in: reopened, now: now))
        let incoming = item("New reservation", at: 550, duration: 5)
        try reopened.storeTask(incoming)
        XCTAssertThrowsError(try result.undo(in: reopened))
        try reopened.delete(WorkItem.self, id: incoming.id)
        XCTAssertThrowsError(try result.undo(in: reopened, calendarBlocks: busy(550, 560)))
        try result.undo(in: reopened)
        XCTAssertEqual(try reopened.get(WorkItem.self, id: a.id), a)
        XCTAssertEqual(try reopened.get(WorkItem.self, id: b.id), b)
        XCTAssertThrowsError(try result.undo(in: reopened))
    }

    func testUndoDoesNotRemoveFreshEditsOrLinks() throws {
        let a = item("A", at: 540)
        let db = try database([a])
        let options = Reschedule.Options(day: day)
        let now = clock(600)
        let report = try Reschedule.preview(options, in: db, now: now)
        let result = try Reschedule.apply(options, digest: report.digest, in: db, now: now)
        var linked = item("Another task", at: nil)
        linked.waitsFor = [a.id]
        try db.storeTask(linked)
        XCTAssertThrowsError(try result.undo(in: db))
        try db.delete(WorkItem.self, id: linked.id)
        var fresh = try XCTUnwrap(db.get(WorkItem.self, id: a.id))
        fresh.title = "Independent edit"
        try db.storeTask(fresh)
        XCTAssertThrowsError(try result.undo(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: a.id), fresh)
    }

    func testSkippedAndRepeatedClockHours() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let helper = Planner(calendar: calendar)
        let spring = try XCTUnwrap(TaskCapture.date("2027-03-14", calendar: calendar))
        let before = try XCTUnwrap(helper.date(on: spring, minute: 110))
        let missed = item("Task", at: 0, duration: 45, on: spring)
        var request = Reschedule.Options(day: spring, start: 0, end: 240)
        let recovered = try Reschedule.preview(request, tasks: [missed], planner: helper, now: before)
        XCTAssertEqual(recovered.changes.first?.after.minute, 180)
        request.resume = 150
        XCTAssertThrowsError(try Reschedule.preview(request, tasks: [missed], planner: helper, now: before))
        let fall = try XCTUnwrap(TaskCapture.date("2027-11-07", calendar: calendar))
        let second = try XCTUnwrap(helper.date(on: fall, minute: 65)).addingTimeInterval(3600)
        let earlier = item("First fold", at: 75, duration: 15, on: fall)
        let after = try Reschedule.preview(.init(day: fall, start: 0, end: 240), tasks: [earlier], planner: helper, now: second)
        XCTAssertEqual(after.rows.first?.causes, [.missed])
        XCTAssertEqual(after.changes.first?.after.minute, 120)
    }

    func testUnselectedOverflowAndUnknownTasksCannotSlipIntoApply() throws {
        let list = (0...Reschedule.selectionLimit).map { item("Overflow \($0)", at: 60 + $0, duration: 1) }
        var options = Reschedule.Options(day: day, days: 7)
        let now = clock(660)
        let result = try Reschedule.preview(options, tasks: list, now: now)
        XCTAssertEqual(result.selectedCount, Reschedule.selectionLimit)
        XCTAssertEqual(result.rows.last?.state, .excluded)
        XCTAssertEqual(result.changes.count, Reschedule.selectionLimit)
        options.selection = list.map(\.id)
        XCTAssertThrowsError(try Reschedule.preview(options, tasks: list, now: now))
        options.selection = [list[Reschedule.selectionLimit].id]
        let last = try Reschedule.preview(options, tasks: list, now: now)
        XCTAssertEqual(last.changes.first?.id, list[Reschedule.selectionLimit].id)
    }

    func testSkipWeekendRepeatLimitAndUndoRetainsRepeatOptions() throws {
        let friday = planner.addingDays(4, to: day)
        let monday = planner.addingDays(7, to: day)
        var stop = item("Final proof", at: 900, on: friday)
        try stop.setRecurrence(.weekly, options: Recurrence(until: friday))
        var repeatable = item("Weekly draft", at: 930, on: friday)
        try repeatable.setRecurrence(.weekly, options: Recurrence(remaining: 3))
        let db = try database([stop, repeatable])
        let options = Reschedule.Options(day: friday, days: 4, resume: 1440, skipWeekends: true)
        let report = try Reschedule.preview(options, in: db, now: clock(480, day: friday))
        XCTAssertEqual(report.deferredCount, 1)
        XCTAssertEqual(report.changes.first?.id, repeatable.id)
        XCTAssertEqual(report.changes.first?.after.day, monday)
        XCTAssertEqual(report.rows.first?.state, .deferred)
        XCTAssertTrue(report.rows.last?.explanation?.contains("repeat") == true)
        let receipt = try Reschedule.apply(options, digest: report.digest, in: db, now: clock(480, day: friday))
        XCTAssertEqual(try db.get(WorkItem.self, id: stop.id), stop)
        XCTAssertEqual(try db.get(WorkItem.self, id: repeatable.id)?.recurrence, repeatable.recurrence)
        try receipt.undo(in: db)
        XCTAssertEqual(try db.get(WorkItem.self, id: repeatable.id), repeatable)
    }

    func testFocusPauseAndNewWorkHoursProtectMoves() throws {
        let task = item("Timed task", at: 540)
        let options = Reschedule.Options(day: day)
        let db = try database([task])
        let now = clock(635)
        let suggested = try Reschedule.preview(options, in: db, now: now)
        var focus = FocusSession(task: task, minutes: 25, now: clock(630))
        focus.pause(at: now)
        try db.save(focus)
        let frozen = try Reschedule.preview(options, in: db, now: now)
        XCTAssertEqual(frozen.rows.first?.state, .protected)
        XCTAssertThrowsError(try Reschedule.apply(options, digest: suggested.digest, in: db, now: now))
        try db.delete(FocusSession.self, id: focus.id)
        let changed = try Reschedule.apply(options, digest: suggested.digest, in: db, now: now)
        try db.save(focus)
        XCTAssertThrowsError(try changed.undo(in: db))
        try db.delete(FocusSession.self, id: focus.id)
        try WorkHours().save(replacing: nil, in: db)
        XCTAssertThrowsError(try changed.undo(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id)?.minute, 645)
    }
}
