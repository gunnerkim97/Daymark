import XCTest
@testable import DaymarkCore

final class WorkloadForecastTests: XCTestCase {
    private var calendar: Calendar { Calendar(identifier: .gregorian) }
    private var first: Date { TaskCapture.date("2040-02-13", calendar: calendar)! }
    private var second: Date { Planner(calendar: calendar).addingDays(1, to: first) }
    private var window: PlannerRequest {
        PlannerRequest(day: first, now: first, days: 2, start: 540, end: 720)
    }
    private func work(_ title: String, day: Date? = nil, at time: Int? = nil, duration: Int, due: Date? = nil) -> WorkItem {
        var value = WorkItem(title: title)
        value.day = day
        value.minute = time
        value.duration = duration
        value.deadline = due
        return value
    }

    func testForecastPreservesOverlapsAndReturnsARealAlternative() throws {
        let a = work("Call", day: first, at: 600, duration: 45)
        let b = work("Demo", day: first, at: 615, duration: 45)
        let report = try WorkloadForecast(tasks: [a,b], request: window)
        XCTAssertEqual(report.days.count, 2)
        XCTAssertEqual(report.committedMinutes, 60)
        XCTAssertEqual(report.days[0].schedule.conflictMinutes, 30)
        XCTAssertEqual(report.concerns.map(\.kind), [.conflict, .conflict])
        let trial = try report.trial(minutes: 90, through: first)
        XCTAssertEqual(trial.longest, 60)
        XCTAssertEqual(trial.total, 120)
        XCTAssertNil(trial.first)
        XCTAssertEqual(trial.later?.day, second)
        XCTAssertEqual(trial.later?.minute, 540)
        let fits = try report.trial(minutes: 60, through: first)
        XCTAssertEqual(fits.first?.minute, 540)
        XCTAssertNil(fits.later)
    }

    func testForecastIncludesTransitivePrerequisitesWithoutUnrelatedInbox() throws {
        let firstTask = work("Approve", duration: 20)
        var secondTask = work("Proof", duration: 30)
        secondTask.waitsFor = [firstTask.id]
        var dependent = work("Print", duration: 30, due: first)
        dependent.waitsFor = [secondTask.id]
        let unrelated = work("Buy coffee", duration: 30)
        let later = work("Buy bread", duration: 30, due: Planner().addingDays(4, to: first))
        let report = try WorkloadForecast(tasks: [later,dependent,unrelated,firstTask,secondTask], request: window)
        XCTAssertEqual(report.unscheduledCount, 1)
        XCTAssertEqual(report.proposalCount, 3)
        XCTAssertEqual(report.days[0].proposals.map(\.id), [firstTask.id, secondTask.id, dependent.id])
        XCTAssertEqual(report.days[0].proposals.map { $0.after.minute }, [540,570,600])
        XCTAssertEqual(report.days[0].available, 100)
        XCTAssertEqual(report.days[0].longest, 90)
        XCTAssertTrue(report.concerns.isEmpty)
        XCTAssertNil(dependent.minute)
    }

    func testForecastHoldsBackPausedAndImpossibleWork() throws {
        var a = work("Waiting", duration: 30, due: first)
        a.progress = .hold
        let b = work("Too long", day: first, duration: 181)
        let c = work("Too late", day: second, at: 620, duration: 15, due: first)
        var d = work("Needs approval", day: first, duration: 15)
        d.waitsFor = [a.id]
        let report = try WorkloadForecast(tasks: [a,b,c,d], request: window)
        XCTAssertEqual(report.concerns.count, 4)
        XCTAssertEqual(report.concerns.first { $0.id == a.id }?.kind, .held)
        XCTAssertEqual(report.concerns.first { $0.id == b.id }?.kind, .noSlot)
        XCTAssertEqual(report.concerns.first { $0.id == c.id }?.kind, .late)
        XCTAssertEqual(report.concerns.first { $0.id == d.id }?.kind, .dependency)
        XCTAssertEqual(report.proposalCount, 0)
    }

    func testElapsedMinutesAndQuarterHoursAreDistinct() throws {
        var request = window
        request.now = first.addingTimeInterval(547 * 60 + 1)
        let a = work("Earlier", day: first, at: 480, duration: 40)
        let report = try WorkloadForecast(tasks: [a], request: request)
        XCTAssertEqual(report.days[0].available, 172)
        XCTAssertEqual(report.days[0].longest, 165)
        XCTAssertEqual(report.concerns.first?.kind, .missed)
        XCTAssertEqual(try report.trial(minutes: 165, through: first).first?.minute, 555)
        XCTAssertNil(try report.trial(minutes: 166, through: first).first)
    }

    func testProjectedBlocksConsumeTheirGapsAndRespectDaysOff() throws {
        let meal = WorkHoursBreak(start: 600, end: 630)
        let morning = WorkHoursDay(start: 540, end: 720, breaks: [meal])
        var week = WorkHours()
        week.exceptions = [WorkHoursException(date: first, hours: morning),
                           WorkHoursException(date: second, hours: WorkHoursDay(working: false))]
        var request = window
        request.workHours = week
        request.gap = 10
        let a = work("Review", day: first, duration: 45)
        let b = work("Meeting", day: first, at: 675, duration: 45)
        let result = try WorkloadForecast(tasks: [a,b], request: request)
        XCTAssertEqual(result.days[0].initial.breakMinutes, 30)
        XCTAssertEqual(result.committedMinutes, 55)
        XCTAssertEqual(result.suggestedMinutes, 55)
        XCTAssertEqual(result.openMinutes, 40)
        XCTAssertTrue(result.days[1].initial.off)
        XCTAssertEqual(try result.trial(minutes: 30, through: second).first?.minute, 630)
    }

    func testOverlayReservesTimeWithoutAppearingAsAConcern() throws {
        let event = CalendarBusySpan(key: "opaque", start: first.addingTimeInterval(540 * 60),
                                     end: first.addingTimeInterval(610 * 60))
        let blocks = event.blocks(in: DateInterval(start: first, end: second))
        let task = work("Existing", day: first, at: 585, duration: 30)
        let result = try WorkloadForecast(tasks: blocks + [task], request: window)
        XCTAssertEqual(result.concerns.map(\.id), [task.id])
        XCTAssertEqual(result.committedMinutes, 75)
        XCTAssertEqual(result.days[0].longest, 105)
    }

    func testInvalidTrialsAndDuplicateInputsAreRejected() throws {
        let a = work("A task", day: first, duration: 15)
        XCTAssertThrowsError(try WorkloadForecast(tasks: [a,a], request: window))
        let value = try WorkloadForecast(tasks: [a], request: window)
        XCTAssertThrowsError(try value.trial(minutes: 0, through: second))
        XCTAssertThrowsError(try value.trial(minutes: 1441, through: first))
        XCTAssertThrowsError(try value.trial(minutes: 30, through: Planner().addingDays(1, to: second)))
        var request = window
        request.days = 0
        XCTAssertThrowsError(try WorkloadForecast(tasks: [], request: request))
    }
}
