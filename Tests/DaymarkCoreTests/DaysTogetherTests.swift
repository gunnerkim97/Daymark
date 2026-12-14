import XCTest
@testable import DaymarkCore

final class DaysTogetherTests: XCTestCase {
    let planner = Planner()
    var before: Date { TaskCapture.date("2024-02-28")! }
    var plan: TogetherPlan { .sixDays(after: before) }
    func day(_ offset: Int) -> Date { planner.addingDays(offset, to: plan.first) }
    func work(_ title: String, _ offset: Int, _ minute: Int? = nil) -> WorkItem {
        var item = WorkItem(title: title)
        item.day = day(offset)
        item.minute = minute
        item.createdAt = before
        return item
    }
    func event(_ index: Int) -> [WorkItem] {
        let date = day(index)
        let span = CalendarBusySpan(key: "event", title: "Do not display",
            start: planner.date(on: date, minute: 540)!, end: planner.date(on: date, minute: 600)!)
        return span.blocks(in: DateInterval(start: date, end: day(index + 1)), showTitles: true)
    }
    func testSixDayExerciseIncludesLeapDayAndProtectsInstallation() throws {
        XCTAssertEqual(day(0), TaskCapture.date("2024-02-29"))
        let source = try XCTUnwrap(TogetherBoard(plan: plan, schedule: .init(now: before)))
        XCTAssertEqual(source.options.map { $0.leave.map(\.cost) }, [[1,1], [2,0], [1,1]])
        XCTAssertEqual(source.options.map(\.state), [.clear, .over, .clear])
        let install = work("Installation", 1, 690), draft = work("Design", 4)
        var edited = plan
        edited.protectedIDs.insert(install.id)
        let board = try XCTUnwrap(TogetherBoard(plan: edited, schedule: .init(now: before, tasks: [install, draft])))
        XCTAssertEqual(board.options.map(\.state), [.fixed, .fixed, .review])
        XCTAssertEqual(board.next?.start, day(2))
        XCTAssertEqual(board.options[0].work.first?.lock, .manual)
        let moves = board.preview(start: day(2))
        XCTAssertTrue(moves.canReview)
        XCTAssertEqual(moves.changes.first?.id, draft.id)
        XCTAssertEqual(moves.changes.first?.after.day, day(6))
        XCTAssertEqual(moves.changes.first?.after.minute, 540)
        XCTAssertEqual(edited.first, plan.first)
        XCTAssertFalse(board.preview(start: day(0)).canReview)
    }

    func testExplicitOverridesUnknownHoursWeekAndChangingBudget() throws {
        var test = plan
        test.followsHours = true
        test.people[0].exceptions = []
        test.people.append(.init("다른 사용자", allowance: 4, week: Array(repeating: .free, count: 7)))
        let missing = try XCTUnwrap(TogetherBoard(plan: test, schedule: .init(now: before)))
        XCTAssertEqual(missing.options.first?.unknown, 4)
        XCTAssertEqual(missing.options.first?.state, .unknown)
        var hours = WorkHours()
        hours.exceptions = [.init(date: day(0), hours: .init(working: false))]
        let schedule = TogetherSchedule(now: before, hours: hours)
        XCTAssertEqual(TogetherBoard(plan: test, schedule: schedule)?.options.first?.state, .clear)
        test.people[2].mark(.busy, on: day(0))
        XCTAssertEqual(TogetherBoard(plan: test, schedule: schedule)?.options.first?.state, .fixed)
        test.people[2].mark(nil, on: day(0))
        test.people[0].allowance = 0
        XCTAssertEqual(TogetherBoard(plan: test, schedule: schedule)?.options.first?.over, 1)
        test.people[0].mark(.free, on: day(1))
        XCTAssertEqual(TogetherBoard(plan: test, schedule: schedule)?.options.first?.state, .clear)
        test.people[1].mark(.unknown, on: day(2))
        XCTAssertNil(TogetherBoard(plan: test, schedule: schedule)?.options.first(where: { $0.state == .clear }))
        test.people[0].week = []
        XCTAssertNotNil(test.issue())
        XCTAssertNil(TogetherBoard(plan: test, schedule: schedule))
    }

    func testLargePartyGregorianDaysAroundBothClockChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let local = Planner(calendar: calendar)
        for (text, hours) in [("2024-03-09", 47), ("2024-11-02", 49)] {
            let start = try XCTUnwrap(TaskCapture.date(text, calendar: calendar))
            var test = TogetherPlan(first: start, calendar: calendar)
            test.count = 31
            test.length = 3
            test.people = (1...6).map { .init("Person \($0)", allowance: 1) }
            test.people[5].mark(.unknown, on: local.addingDays(1, to: start), calendar: calendar)
            let source = try XCTUnwrap(TogetherBoard(plan: test, schedule: .init(now: start, planner: local)))
            XCTAssertEqual(source.options.count, 29)
            XCTAssertEqual(source.options[0].unknown, 1)
            XCTAssertEqual(source.options[0].leave.map(\.cost), [1,1,1,1,1,1])
            XCTAssertEqual(source.options[0].last.timeIntervalSince(start), Double(hours * 3600))
            XCTAssertEqual(local.minute(of: source.options[0].last), 0)
        }
    }

    func testOvernightFlexibleAndDeadlineItemsCountedOnceAndCalendarTitlesHidden() throws {
        var late = work("Proposal", 1, 1430)
        late.duration = 90
        var due = work("Finish before", 0), backlog = work("Unscheduled", 2)
        due.deadline = day(4)
        backlog.day = nil
        backlog.deadline = day(5)
        var done = work("Finished", 4, 615)
        done.completedAt = before
        let inputs = [late, due, backlog, done, work("Buy", 4)]
        let schedule = TogetherSchedule(now: before, tasks: inputs, context: .init(busy: event(3)))
        let board = try XCTUnwrap(TogetherBoard(plan: plan, schedule: schedule))
        XCTAssertEqual(board.options[0].work.filter { $0.id == late.id }.count, 1)
        let span = board.options[2]
        XCTAssertEqual(span.work.count, 3)
        XCTAssertEqual(span.work.first(where: { $0.lock == .calendar })?.title, "Busy")
        XCTAssertEqual(span.blocked, 1)
        XCTAssertEqual(span.minutes, 120)
        XCTAssertEqual(span.due.count, 2)
        XCTAssertEqual(span.unresolvedDue.map(\.id), [backlog.id])
        XCTAssertFalse(board.preview(start: day(2)).canReview)
        let disabled = try XCTUnwrap(TogetherBoard(plan: plan, schedule: .init(now: before, checkWork: false,
            tasks: inputs, context: .init(busy: event(3)))))
        XCTAssertTrue(disabled.options.allSatisfy { $0.work.isEmpty && $0.due.isEmpty })
        XCTAssertEqual(disabled.options[2].state, .unchecked)
    }

    func testProtectedPrivateRecurringArchivedHeldFocusAndStartedNeverMove() throws {
        var secret = work("Confidential", 4), repeatTask = work("Daily", 4), held = work("Paused", 4)
        secret.tags = ["비공개"]
        repeatTask.repetition = .daily
        held.progress = .hold
        var project = Project(name: "Old")
        project.archived = true
        var old = work("Past", 4)
        old.projectID = project.id
        let current = work("Focus", 4)
        var session = FocusSession(task: current, minutes: 10, now: before)
        session.pause(at: before)
        let started = work("Past time", 2, 540)
        let schedule = TogetherSchedule(now: planner.date(on: day(2), minute: 550)!,
            tasks: [secret, repeatTask, old, current, held, started], projects: [project], sessions: [session])
        let board = try XCTUnwrap(TogetherBoard(plan: plan, schedule: schedule))
        let span = board.options[2]
        XCTAssertEqual(span.blocked, 6)
        XCTAssertEqual(Set(span.work.compactMap { $0.lock?.rawValue }).count, 6)
        XCTAssertEqual(span.work.first(where: { $0.id == secret.id })?.title, "Private task")
        XCTAssertFalse(board.preview(start: span.start).canReview)
        XCTAssertEqual(board.options[0].state, .past)
    }

    func testMovesRespectDependenciesBreaksEventsQuarterHoursAndGap() throws {
        let prep = work("Prep", 4, 540)
        var follow = work("Follow", 5)
        follow.waitsFor = [prep.id]
        follow.priority = 2
        var hours = WorkHours()
        hours.exceptions = [.init(date: day(6), hours: .init(start: 540, end: 720, breaks: [.init(start: 645, end: 665)]))]
        let schedule = TogetherSchedule(now: day(2), tasks: [follow, prep], hours: hours,
            context: .init(busy: event(6), gap: 10))
        let board = try XCTUnwrap(TogetherBoard(plan: plan, schedule: schedule))
        let moves = board.preview(start: day(2))
        XCTAssertTrue(moves.canReview)
        XCTAssertEqual(moves.changes.map(\.id), [prep.id, follow.id])
        XCTAssertEqual(moves.changes.map(\.after.day), [day(6), day(6)])
        XCTAssertEqual(moves.changes.map(\.after.minute), [615, 675])
        follow.waitsFor = [UUID()]
        let blocked = try XCTUnwrap(TogetherBoard(plan: plan, schedule: .init(now: day(2), tasks: [follow, prep])))
        XCTAssertFalse(blocked.preview(start: day(2)).canReview)
    }

    func testDeadlineSpillAndIncompleteCoverageNeverAuthorizePartialChanges() throws {
        var urgent = work("Due Monday", 4)
        urgent.deadline = day(4)
        urgent.duration = 75
        let tasks = [work("Move", 4), urgent]
        let board = try XCTUnwrap(TogetherBoard(plan: plan, schedule: .init(now: day(2), tasks: tasks)))
        let moves = board.preview(start: day(2))
        XCTAssertEqual(moves.changes.count, 1)
        XCTAssertEqual(moves.unresolved.first?.later, day(6))
        XCTAssertEqual(moves.lateMinutes, 75)
        XCTAssertFalse(moves.canReview)
        let calendar = TogetherContext(covered: Set((2...5).map(day)))
        let partial = try XCTUnwrap(TogetherBoard(plan: plan, schedule: .init(now: before, tasks: tasks, context: calendar)))
        XCTAssertEqual(partial.options[0].state, .unchecked)
        XCTAssertFalse(partial.preview(start: day(2)).canReview)
        XCTAssertNotNil(partial.preview(start: day(2)).warning)
    }

    func testNextBreakSkipsEarlierSpanThatCannotMoveAndKeepsManualUnknownsOut() throws {
        var test = plan
        var urgent = work("Review", 1)
        urgent.deadline = day(1)
        let schedule = TogetherSchedule(now: day(0), tasks: [urgent])
        let board = try XCTUnwrap(TogetherBoard(plan: test, schedule: schedule))
        XCTAssertEqual(board.options.first?.state, .review)
        XCTAssertFalse(board.preview(start: day(0)).canReview)
        XCTAssertEqual(board.next?.start, day(2))
        test.people[0].week = Array(repeating: .unknown, count: 7)
        let pending = try XCTUnwrap(TogetherBoard(plan: test, schedule: .init(now: day(2), tasks: [work("Another", 4)])))
        XCTAssertFalse(pending.preview(start: day(2)).canReview)
        XCTAssertNil(pending.preview(start: day(2)).unresolved.first?.later)
    }

    func testSpringGapDoesNotOfferMissingMinutesAndFoldDoesNotDoubleBook() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let local = Planner(calendar: calendar)
        for (label, start, end, minute) in [("2024-03-09", 100, 270, 180), ("2024-11-02", 60, 120, 60)] {
            let first = try XCTUnwrap(TaskCapture.date(label, calendar: calendar))
            var test = TogetherPlan(first: first, calendar: calendar)
            test.count = 1
            test.length = 1
            test.people[0].week = Array(repeating: .free, count: 7)
            let tomorrow = local.addingDays(1, to: first)
            test.people[0].mark(.work, on: tomorrow, calendar: calendar)
            var item = WorkItem(title: "Block")
            item.day = first
            item.duration = 60
            var other = item
            other.id = UUID()
            let schedule = TogetherSchedule(now: first, planner: local, tasks: [item, other], context: .init(start: start, end: end))
            let preview = try XCTUnwrap(TogetherBoard(plan: test, schedule: schedule)).preview(start: first)
            XCTAssertEqual(preview.changes.first?.after.minute, minute)
            XCTAssertEqual(preview.changes.first?.after.day, tomorrow)
            XCTAssertEqual(preview.changes.count, 1)
            XCTAssertEqual(preview.unresolved.count, 1)
            XCTAssertFalse(preview.canReview)
        }
    }

    func testGapsCrossMidnightAndUntimedWorkDoesNotOccupyCalendarBlocks() throws {
        var test = plan
        test.people[0].mark(.work, on: day(6))
        test.people[0].mark(.work, on: day(7))
        var hours = WorkHours()
        hours.exceptions = [
            .init(date: day(6), hours: .init(start: 1410, end: 1440)),
            .init(date: day(7), hours: .init(start: 0, end: 120))
        ]
        let first = work("Part A", 4)
        var second = work("Part B", 5)
        second.waitsFor = [first.id]
        let schedule = TogetherSchedule(now: day(2), tasks: [first, second, work("Other", 7)], hours: hours, context: .init(gap: 20))
        let moves = try XCTUnwrap(TogetherBoard(plan: test, schedule: schedule)).preview(start: day(2))
        XCTAssertTrue(moves.canReview)
        XCTAssertEqual(moves.changes.map(\.after.day), [day(6), day(7)])
        XCTAssertEqual(moves.changes.map(\.after.minute), [1410, 30])
    }
}
