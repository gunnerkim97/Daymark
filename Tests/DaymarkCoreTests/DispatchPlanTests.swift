import XCTest
@testable import DaymarkCore

final class DispatchPlanTests: XCTestCase {
    private let planner = Planner()
    private var day: Date { TaskCapture.date("2029-06-13")! }

    private func trip(_ stops: [ErrandStop], leaving: Int = 540, travel: Int? = 10) -> DispatchPlan {
        .init(title: "Print run", day: day, origin: "Studio", leave: leaving, defaultTravel: travel, stops: stops)
    }

    func testSixStopsAreBoundedAndTiesKeepInputOrder() throws {
        let stops = (1...6).map { ErrandStop(place: "Shop \($0)", service: 5) }
        var plan = trip(stops)
        let report = try plan.solve()
        XCTAssertEqual(report.feasibleCount, 720)
        XCTAssertEqual(report.best?.order, stops.map(\.id))
        XCTAssertNotEqual(report.best, report.alternate)
        XCTAssertEqual(report.best?.travel, 70)
        XCTAssertEqual(report.best?.service, 30)
        XCTAssertEqual(report.best?.duration, 100)
        XCTAssertEqual(report.best?.defaults, 7)
        XCTAssertEqual(report.best?.finish, 640)
        XCTAssertNil(report.best?.margin)
        XCTAssertNil(report.shorter)
        plan.stops.append(ErrandStop(place: "Seventh"))
        XCTAssertThrowsError(try plan.solve())
    }

    func testDirectedEstimatesNeverBorrowTheReverseAndZeroIsExplicit() throws {
        let first = ErrandStop(place: "Printer")
        let second = ErrandStop(place: "Exhibition")
        var plan = trip([first, second], travel: nil)
        plan.setEstimate(from: nil, to: first.id, minutes: 7)
        plan.setEstimate(from: first.id, to: second.id, minutes: 50)
        plan.setEstimate(from: second.id, to: nil, minutes: 8)
        plan.setEstimate(from: nil, to: second.id, minutes: 8)
        plan.setEstimate(from: first.id, to: nil, minutes: 7)
        let partly = try plan.solve()
        XCTAssertEqual(partly.missingLegs, 1)
        XCTAssertEqual(partly.feasibleCount, 1)
        XCTAssertEqual(partly.best?.order, [first.id, second.id])
        plan.setEstimate(from: second.id, to: first.id, minutes: 0)
        let both = try plan.solve()
        XCTAssertEqual(both.best?.order, [second.id, first.id])
        XCTAssertEqual(both.missingLegs, 0)
        XCTAssertEqual(both.best?.travel, 15)
        XCTAssertEqual(both.best?.defaults, 0)
        XCTAssertEqual(both.alternate?.travel, 65)
        plan.setEstimate(from: nil, to: first.id, minutes: nil)
        plan.setEstimate(from: nil, to: second.id, minutes: nil)
        let none = try plan.solve()
        XCTAssertNil(none.best)
        XCTAssertEqual(none.issues.first?.kind, .missingEstimate)
        XCTAssertEqual(none.missingLegs, 2)
    }

    func testLunchClosureAndEntireServiceMustFitOneWindow() throws {
        let store = ErrandStop(place: "Store", service: 20, first: .init(540, 720), second: .init(780, 840))
        var plan = trip([store], leaving: 691)
        let route = try XCTUnwrap(plan.solve().best)
        let row = try XCTUnwrap(route.visits.first)
        XCTAssertEqual(row.arrival, 701)
        XCTAssertEqual(row.start, 780)
        XCTAssertEqual(row.end, 800)
        XCTAssertEqual(route.waiting, 79)
        XCTAssertEqual(route.finish, 810)
        XCTAssertEqual(route.travel + route.service + route.waiting, route.duration)
        plan.waitLimit = 78
        XCTAssertEqual(try plan.solve().issues.first?.kind, .waiting)
        plan.waitLimit = 79
        XCTAssertEqual(try plan.solve().best, route)
        plan.leave = 690
        XCTAssertEqual(try plan.solve().best?.visits.first?.end, 720)
        XCTAssertEqual(try plan.solve().best?.waiting, 0)
        plan.leave = 811
        let tooLate = try plan.solve()
        XCTAssertNil(tooLate.best)
        XCTAssertEqual(tooLate.issues.first?.kind, .closed)
        XCTAssertEqual(tooLate.issues.first?.overBy, 1)
    }

    func testOptionalPickupNeverDefeatsRequiredPrecedence() throws {
        let printer = ErrandStop(place: "Pickup", service: 20, optional: true)
        let editor = ErrandStop(place: "Editor", service: 20, after: printer.id)
        let supplies = ErrandStop(place: "Supplies", service: 15, optional: true)
        var plan = trip([editor, printer, supplies])
        plan.due = 635
        let onTime = try plan.solve()
        XCTAssertEqual(onTime.feasibleCount, 4)
        XCTAssertEqual(onTime.best?.visits.count, 3)
        XCTAssertEqual(onTime.best?.margin, 0)
        XCTAssertEqual(onTime.shorter?.order, [printer.id, editor.id])
        XCTAssertEqual(onTime.shorter?.margin, 25)
        let delayed = try plan.solve(delay: .init(at: printer.id, minutes: 20))
        XCTAssertEqual(delayed.best?.order, [printer.id, editor.id])
        XCTAssertEqual(delayed.best?.skipped, [supplies.id])
        XCTAssertEqual(delayed.best?.margin, 5)
        XCTAssertEqual(try plan.solve(), onTime)
        let missed = try plan.solve(delay: .init(minutes: 26))
        XCTAssertNil(missed.best)
        XCTAssertEqual(missed.issues.first?.kind, .lateReturn)
        XCTAssertEqual(missed.issues.first?.overBy, 1)
    }

    func testDeadlineSuggestionIncludesReturnAndRespectsAppointmentsAndClosures() throws {
        let market = ErrandStop(place: "Market", service: 25, first: .init(480, 735), second: .init(810, 960))
        var plan = trip([market], leaving: 720, travel: 20)
        plan.due = 805
        let result = try plan.solve()
        XCTAssertTrue(result.routes.isEmpty)
        XCTAssertEqual(result.feasibleCount, 0)
        XCTAssertEqual(result.suggestedFinish, 855)
        XCTAssertEqual(result.issues.first?.overBy, 50)
        var appointment = WorkItem(title: "Private event")
        appointment.day = day
        appointment.minute = 840
        appointment.duration = 30
        let blocked = try plan.solve(tasks: [appointment])
        XCTAssertNil(blocked.suggestedFinish)
        XCTAssertTrue(blocked.issues.contains { $0.kind == .busy })
        appointment.minute = 855
        XCTAssertEqual(try plan.solve(tasks: [appointment]).suggestedFinish, 855)
        plan.due = result.suggestedFinish
        let changed = try plan.solve(tasks: [appointment])
        XCTAssertEqual(changed.best?.finish, 855)
        XCTAssertNil(changed.suggestedFinish)
        plan.due = 805
        plan.defaultTravel = nil
        plan.setEstimate(from: nil, to: market.id, minutes: 20)
        XCTAssertNil(try plan.solve().suggestedFinish)
    }

    func testLockedVisitsStayInPlaceDuringADelay() throws {
        let first = ErrandStop(place: "Orange")
        let later = ErrandStop(place: "Red")
        let optional = ErrandStop(place: "Blue", optional: true)
        let plan = trip([first, later, optional])
        let check = try plan.solve(delay: .init(at: first.id, minutes: 10), locked: [optional.id, later.id])
        XCTAssertEqual(check.best?.order, [optional.id, later.id, first.id])
        XCTAssertEqual(check.best?.service, 55)
        XCTAssertNil(check.shorter)
        XCTAssertThrowsError(try plan.solve(delay: .init(minutes: 10), locked: [optional.id]))
        XCTAssertThrowsError(try plan.solve(delay: .init(at: later.id, minutes: 10), locked: [later.id]))
        XCTAssertThrowsError(try plan.solve(locked: [later.id, later.id]))
        XCTAssertThrowsError(try plan.solve(locked: [UUID()]))
    }

    func testAppointmentInsideWaitAndTouchingReturnBoundary() throws {
        let plan = trip([.init(place: "Lab", first: .init(600, 690))])
        let end = try XCTUnwrap(plan.solve().best?.finish)
        XCTAssertEqual(end, 625)
        var task = WorkItem(title: "Private appointment")
        task.day = day
        task.minute = 575
        task.duration = 5
        let blocked = try plan.solve(tasks: [task])
        XCTAssertNil(blocked.best)
        XCTAssertEqual(blocked.issues.first?.kind, .busy)
        XCTAssertFalse(blocked.issues.first?.message.contains("Private") ?? true)
        task.minute = end
        XCTAssertEqual(try plan.solve(tasks: [task]).best?.finish, end)
        task.minute = end - 1
        XCTAssertNil(try plan.solve(tasks: [task]).best)
        task.minute = plan.leave - 5
        XCTAssertNotNil(try plan.solve(tasks: [task]).best)
        task.day = planner.addingDays(-1, to: day)
        task.minute = 1430
        task.duration = 600
        XCTAssertNil(try plan.solve(tasks: [task]).best)
    }

    func testTimeChangesRejectFoldAndGapButAllowSafeLocalIntervals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let local = Planner(calendar: calendar)
        var plan = trip([.init(place: "Station", service: 20)])
        for (text, minute) in [("2026-03-08", 150), ("2026-11-01", 90)] {
            plan.day = TaskCapture.date(text, calendar: calendar)!
            plan.leave = minute
            XCTAssertThrowsError(try plan.solve(planner: local))
            plan.leave = minute - 45
            plan.stops[0].service = 90
            let conflict = try plan.solve(planner: local)
            XCTAssertNil(conflict.best)
            XCTAssertEqual(conflict.issues.first?.kind, .clockChange)
            plan.leave = 480
            XCTAssertEqual(try plan.solve(planner: local).best?.finish, 590)
            plan.stops[0].first = .init(minute, 900)
            XCTAssertThrowsError(try plan.solve(planner: local))
            plan.stops[0].first = .allDay
        }
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        plan.day = TaskCapture.date("2026-03-08", calendar: calendar)!
        plan.leave = 150
        XCTAssertEqual(try plan.solve(planner: Planner(calendar: calendar)).best?.finish, 260)
    }

    func testMidnightIsExclusiveAndWeeklyBreaksCanBeRespected() throws {
        var plan = trip([.init(place: "Night lab", service: 10)], leaving: 1410)
        XCTAssertEqual(try plan.solve().best?.finish, 1440)
        XCTAssertNil(try plan.solve(delay: .init(minutes: 1)).best)
        plan.leave = 690
        var profile = WorkHours()
        profile.exceptions = [.init(date: day, hours: .init(breaks: [.init(start: 710, end: 790)]))]
        XCTAssertEqual(try plan.solve(hours: profile).issues.first?.kind, .workHours)
        plan.useWorkHours = false
        XCTAssertEqual(try plan.solve(hours: profile).best?.finish, 720)
        plan.leave = 1430
        XCTAssertThrowsError(try plan.solve(delay: .init(minutes: 20)))
    }

    func testInvalidInputsFailBeforeSearchAndRemovalCleansLinks() throws {
        let one = ErrandStop(place: "A")
        let two = ErrandStop(place: "B", after: one.id)
        var plan = trip([one, two])
        var copy = plan
        copy.stops[0].after = two.id
        XCTAssertThrowsError(try copy.solve())
        copy = plan
        copy.stops[1] = one
        XCTAssertThrowsError(try copy.solve())
        copy = plan
        copy.stops[1].second = .init(900, 910)
        XCTAssertThrowsError(try copy.solve())
        copy = plan
        copy.stops[1].service = Int.max
        XCTAssertThrowsError(try copy.solve())
        copy = plan
        copy.travel = [.init(from: one.id, to: two.id, minutes: 10), .init(from: one.id, to: two.id, minutes: 20)]
        XCTAssertThrowsError(try copy.solve())
        copy = plan
        copy.setEstimate(from: UUID(), to: one.id, minutes: 5)
        XCTAssertThrowsError(try copy.solve())
        plan.setEstimate(from: one.id, to: two.id, minutes: 5)
        plan.removeStop(one.id)
        XCTAssertNil(plan.stops.first?.after)
        XCTAssertEqual(plan.travel.count, 0)
        XCTAssertEqual(try plan.solve().best?.order, [two.id])
    }

    func testLinkedTaskPrerequisitesConstrainOrderAndRejectMissingOrStaleEstimates() throws {
        var pickup = WorkItem(title: "Pick up print")
        pickup.duration = 15
        var drop = WorkItem(title: "Pass to editor")
        drop.waitsFor = [pickup.id]
        drop.duration = 15
        let a = ErrandStop(place: "Shop", taskID: pickup.id)
        let b = ErrandStop(place: "Editor", taskID: drop.id)
        var plan = trip([b, a])
        XCTAssertEqual(try plan.solve(tasks: [pickup, drop]).best?.order, [a.id, b.id])
        plan.stops[1].after = b.id
        XCTAssertThrowsError(try plan.solve(tasks: [pickup, drop]))
        plan.stops[1].after = nil
        XCTAssertThrowsError(try plan.solve(tasks: [drop]))
        var previous = pickup
        previous.duration = 25
        XCTAssertThrowsError(try plan.solve(tasks: [previous, drop]))
        plan.removeStop(a.id)
        XCTAssertThrowsError(try plan.solve(tasks: [pickup, drop]))
        pickup.day = day
        pickup.minute = 500
        XCTAssertEqual(try plan.solve(tasks: [pickup, drop]).best?.order, [b.id])
        pickup.minute = 590
        XCTAssertNil(try plan.solve(tasks: [pickup, drop]).best)
        pickup.minute = 490
        XCTAssertThrowsError(try plan.solve(tasks: [pickup, drop], now: planner.date(on: day, minute: 511)))
        pickup.completedAt = day
        XCTAssertNotNil(try plan.solve(tasks: [pickup, drop]).best)
    }
}
