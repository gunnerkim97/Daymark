import XCTest
import DaymarkCore

final class WorkHoursTests: XCTestCase {
    private var planner: Planner { Planner(calendar: Calendar(identifier: .gregorian)) }
    private var monday: Date {
        planner.calendar.date(from: DateComponents(year: 2026, month: 12, day: 14))!
    }
    private func task(_ title: String, day: Date? = nil, start: Int? = nil, minutes: Int = 30) -> WorkItem {
        var task = WorkItem(title: title)
        task.day = day
        task.minute = start
        task.duration = minutes
        return task
    }
    private func database() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("Hours.sqlite"))
    }

    func testRemainingCapacityUsesUnionAndOnlyUnelapsedMinutes() throws {
        var hours = WorkHours()
        hours.week[1].breaks = [.init(start: 720, end: 780, title: "Lunch")]
        let event = CalendarBusySpan(key: "fixture", start: planner.date(on: monday, minute: 660)!,
                                     end: planner.date(on: monday, minute: 750)!)
        let blocks = event.blocks(in: DateInterval(start: monday, duration: 86400))
        let overlapping = task("Client call", day: monday, start: 690, minutes: 60)
        let now = planner.date(on: monday, minute: 600)!.addingTimeInterval(1)
        let request = PlannerRequest(day: monday, now: now, workHours: hours)
        let capacity = try XCTUnwrap(planner.capacities(tasks: blocks + [overlapping], request: request).first)
        XCTAssertEqual(capacity.totalMinutes, 420)
        XCTAssertEqual(capacity.breakMinutes, 60)
        XCTAssertEqual(capacity.remainingMinutes, 359)
        XCTAssertEqual(capacity.busyMinutes, 60)
        XCTAssertEqual(capacity.openMinutes, 299)
        XCTAssertEqual(capacity.slots, [601..<660, 780..<1020])
        XCTAssertEqual(capacity.longestOpening, 240)
        XCTAssertEqual(capacity.firstOpening(duration: 45), 615)
        XCTAssertEqual(capacity.firstOpening(duration: 60), 780)
        XCTAssertNil(capacity.firstOpening(duration: 245))
        XCTAssertNotNil(planner.hoursWarning(for: overlapping, workHours: hours))
        let late = task("Night call", day: monday, start: 1410, minutes: 60)
        XCTAssertNotNil(planner.hoursWarning(for: late, workHours: hours))
        XCTAssertNil(planner.hoursWarning(for: late, workHours: nil))
    }

    func testDayOffShortDayAndOneOffWeekendOverride() throws {
        var hours = WorkHours()
        let saturday = planner.addingDays(5, to: monday)
        hours.week[2] = WorkHoursDay(start: 600, end: 690, breaks: [.init(start: 630, end: 645)])
        hours.exceptions = [
            .init(date: monday, hours: .init(working: false)),
            .init(date: saturday, hours: .init(start: 780, end: 900))
        ]
        let request = PlannerRequest(day: monday, now: monday, days: 7, workHours: hours)
        let slots = planner.capacities(tasks: [], request: request)
        XCTAssertEqual(slots.map(\.openMinutes), [0, 75, 480, 480, 480, 120, 0])
        let tue = planner.addingDays(1, to: monday)
        let preview = planner.preview(tasks: [task("Monday", day: monday),
                                               task("Tuesday", day: tue, minutes: 45),
                                               task("Saturday", day: saturday, minutes: 120)], request: request)
        XCTAssertEqual(preview.changes.compactMap { $0.after.minute }, [645, 780])
        XCTAssertEqual(preview.deferred.first?.reason, "This date is a day off.")
    }

    func testBuffersProtectBothSidesOfMidnightAndShortBreaks() {
        let tue = planner.addingDays(1, to: monday)
        let previous = task("Yesterday", day: planner.addingDays(-1, to: monday), start: 1410)
        let next = task("Tomorrow", day: tue, start: 0)
        let request = PlannerRequest(day: monday, now: monday, start: 0, end: 1440, gap: 15)
        XCTAssertEqual(planner.capacities(tasks: [previous, next], request: request).first?.slots, [15..<1425])
        var hours = WorkHours(start: 0, end: 1440)
        hours.week[1].breaks = [.init(start: 30, end: 35)]
        let plan = PlannerRequest(day: monday, now: monday, days: 2, gap: 20, workHours: hours)
        let preview = planner.preview(tasks: [task("Call", day: monday), task("Review", day: monday)], request: plan)
        XCTAssertEqual(preview.changes.compactMap { $0.after.minute }, [0, 60])
        let crossing = PlannerRequest(day: monday, now: planner.date(on: monday, minute: 1410)!,
                                      days: 2, start: 0, end: 1440, gap: 10)
        var late = task("Late", day: monday)
        var early = task("Early", day: tue)
        late.priority = 2
        let midnight = planner.preview(tasks: [late, early], request: crossing)
        XCTAssertEqual(midnight.changes.compactMap { $0.after.minute }, [1410, 15])
        early.priority = 3
        let reverse = planner.preview(tasks: [late, early], request: crossing)
        XCTAssertEqual(reverse.changes.compactMap { $0.after.minute }, [0])
        XCTAssertEqual(reverse.deferred.first?.item.id, late.id)
    }

    func testEarlierDayWinsWhenEqualPriorityTaskWasCreatedLater() {
        var later = task("Tomorrow", day: planner.addingDays(1, to: monday))
        var earlier = task("Today", day: monday)
        later.createdAt = monday.addingTimeInterval(-600)
        earlier.createdAt = monday
        let request = PlannerRequest(day: monday, now: planner.date(on: monday, minute: 1410)!,
                                     days: 2, start: 0, end: 1440, gap: 10)
        let proposal = planner.preview(tasks: [later, earlier], request: request)
        XCTAssertEqual(proposal.changes.map { $0.id }, [earlier.id, later.id])
        XCTAssertEqual(proposal.changes.compactMap { $0.after.minute }, [1410, 15])
        later.priority = 1
        XCTAssertTrue(Planner.order(later, earlier))
        earlier.priority = 1
        later.deadline = later.day
        XCTAssertTrue(Planner.order(later, earlier))
    }

    func testDSTGapAndSecondOccurrenceDoNotCreatePhantomTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let planner = Planner(calendar: calendar)
        let spring = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let march = PlannerRequest(day: spring, now: spring, start: 60, end: 240)
        let windows = planner.capacities(tasks: [], request: march)
        XCTAssertEqual(windows.first?.slots, [60..<120, 180..<240])
        XCTAssertEqual(windows.first?.totalMinutes, 120)
        XCTAssertTrue(planner.preview(tasks: [task("Single block", minutes: 90)], request: march).changes.isEmpty)
        let autumn = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let secondHour = autumn.addingTimeInterval(150 * 60)
        XCTAssertEqual(planner.minute(of: secondHour), 90)
        let november = PlannerRequest(day: autumn, now: secondHour, start: 60, end: 180)
        XCTAssertEqual(planner.capacities(tasks: [], request: november).first?.slots, [120..<180])
        XCTAssertEqual(planner.preview(tasks: [task("After repeat")], request: november).changes.first?.after.minute, 120)
    }

    func testFindOpeningGuardsBreaksChangesAndTheClock() throws {
        var hours = WorkHours()
        hours.week[1].breaks = [.init(start: 600, end: 660, title: "Lunch")]
        let request = PlannerRequest(day: monday, now: monday, gap: 15, workHours: hours)
        let original = task("Review", day: monday, start: 540)
        let candidate = PlannerChange(original, day: monday, minute: 555)
        try planner.checkOpening(candidate, tasks: [original], request: request, now: monday)
        let newItem = task("New meeting", day: monday, start: 590)
        XCTAssertThrowsError(try planner.checkOpening(candidate, tasks: [newItem], request: request, now: monday))
        let past = planner.date(on: monday, minute: 556)!
        XCTAssertThrowsError(try planner.checkOpening(candidate, tasks: [], request: request, now: past))
        XCTAssertEqual(planner.moveWarnings(candidate, tasks: [], workHours: hours, now: past),
                       ["This start time has passed."])
        let overBreak = PlannerChange(original, day: monday, minute: 590)
        XCTAssertThrowsError(try planner.checkOpening(overBreak, tasks: [], request: request, now: monday))
        XCTAssertTrue(planner.moveWarnings(overBreak, tasks: [], workHours: hours, now: monday).first?.contains("Lunch") == true)
    }

    func testFreshClockAndFreshCalendarGateApplyingReviewedChanges() throws {
        let db = try database()
        let task = task("Must not move silently", day: monday)
        try db.storeTask(task)
        let request = PlannerRequest(day: monday, now: monday, gap: 15)
        let preview = planner.preview(tasks: [task], request: request)
        let changedNow = planner.date(on: monday, minute: 540)!.addingTimeInterval(0.5)
        XCTAssertThrowsError(try planner.applyReviewed(preview.changes, request: request, to: db, now: changedNow))
        let span = CalendarBusySpan(key: "event", start: planner.date(on: monday, minute: 580)!,
                                    end: planner.date(on: monday, minute: 595)!)
        let busy = span.blocks(in: DateInterval(start: monday, duration: 86400))
        XCTAssertThrowsError(try planner.applyReviewed(preview.changes, request: request, to: db,
                                                       calendarBlocks: busy, now: monday))
        XCTAssertNil(try db.get(WorkItem.self, id: task.id)?.minute)
        let latest = planner.preview(tasks: [task] + busy, request: request)
        try planner.applyReviewed(latest.changes, request: request, to: db, calendarBlocks: busy, now: monday)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id)?.minute, 615)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testValidationStaleChangesAndDisabledSchedule() throws {
        let db = try database()
        let other = try Database(url: db.url)
        var hours = WorkHours()
        hours.week[1].breaks = [.init(start: 720, end: 800), .init(start: 750, end: 765)]
        XCTAssertThrowsError(try hours.save(replacing: nil, in: db))
        hours.week[1].breaks = [.init(start: 720, end: 800)]
        try hours.save(replacing: nil, in: db)
        XCTAssertEqual(try WorkHours.active(in: other), hours)
        let item = task("Review", day: monday)
        try db.storeTask(item)
        let request = PlannerRequest(day: monday, now: monday, workHours: hours)
        let preview = planner.preview(tasks: [item], request: request)
        var edited = hours
        edited.exceptions = [.init(date: monday, hours: .init(working: false))]
        try edited.save(replacing: hours, in: other)
        XCTAssertThrowsError(try planner.applyReviewed(preview.changes, request: request, to: db, now: monday))
        XCTAssertThrowsError(try hours.save(replacing: hours, in: db))
        var disabled = edited
        disabled.enabled = false
        try disabled.save(replacing: edited, in: db)
        XCTAssertNil(try WorkHours.active(in: other))
        let simple = PlannerRequest(day: monday, now: monday, start: 630, end: 690, workHours: disabled)
        XCTAssertEqual(planner.preview(tasks: [item], request: simple).changes.first?.after.minute, 630)
        let bytes = try Database.encoder().encode(edited)
        let json = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertTrue(json.contains("2026-12-14"))
        XCTAssertEqual(try Database.decoder().decode(WorkHours.self, from: bytes), edited)
    }
}
