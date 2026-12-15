import XCTest
@testable import DaymarkCore

final class RecurrenceTests: XCTestCase {
    private func storage() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("repeat.sqlite"))
    }

    private func day(_ value: String, in calendar: Calendar = .current) throws -> Date {
        try XCTUnwrap(TaskCapture.date(value, calendar: calendar))
    }

    private func dates(_ item: WorkItem, count: Int = 3, completion: Date = Date(),
                       calendar: Calendar = .current) throws -> [String] {
        try item.upcomingRepeats(count: count, ifCompletedAt: completion, calendar: calendar)
            .map { AgentUsageReport.dayKey($0.day, calendar: calendar) }
    }

    func testPlannedAndCompletionBasesAndDeadlineDistance() throws {
        var task = WorkItem(title: "Order a water filter")
        task.day = try day("2027-01-04")
        task.deadline = try day("2027-01-06")
        let done = try day("2027-01-18")
        try task.setRecurrence(.daily, options: Recurrence(every: 3))
        XCTAssertEqual(try dates(task, completion: done), ["2027-01-07", "2027-01-10", "2027-01-13"])
        try task.setRecurrence(.daily, options: Recurrence(every: 3, basis: .completion))
        XCTAssertEqual(try dates(task, completion: done), ["2027-01-21", "2027-01-24", "2027-01-27"])
        let first = try XCTUnwrap(task.upcomingRepeats(ifCompletedAt: done).first)
        XCTAssertEqual(first.deadline, try day("2027-01-23"))
        task.day = nil
        task.deadline = nil
        try task.setRecurrence(.weekly)
        XCTAssertEqual(try dates(task, completion: done), ["2027-01-25", "2027-02-01", "2027-02-08"])
    }

    func testWeekdayGroupsStayTogetherAcrossTheYearAndTravel() throws {
        for location in ["Asia/Seoul", "America/Los_Angeles"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = try XCTUnwrap(TimeZone(identifier: location))
            cal.firstWeekday = location == "Asia/Seoul" ? 1 : 2
            var task = WorkItem(title: "여행 기록")
            task.day = try day("2026-12-28", in: cal)
            try task.setRecurrence(.weekly, options: Recurrence(every: 2, weekdays: [.sun, .wed, .mon]))
            XCTAssertEqual(try dates(task, count: 5, calendar: cal),
                           ["2026-12-30", "2027-01-03", "2027-01-11", "2027-01-13", "2027-01-17"])
            task.day = try day("2026-12-31", in: cal)
            XCTAssertEqual(try dates(task, count: 1, calendar: cal), ["2027-01-03"])
        }
    }

    func testEndIsInclusiveAndAnEndBeforeNextDayIsSafe() throws {
        var task = WorkItem(title: "Write notes")
        task.day = try day("2027-01-31")
        try task.setRecurrence(.monthly, options: Recurrence(until: try day("2027-03-31")))
        XCTAssertEqual(try dates(task, count: 8), ["2027-02-28", "2027-03-31"])
        task.day = try day("2027-04-15")
        XCTAssertTrue(try task.upcomingRepeats().isEmpty)
        let db = try storage()
        try db.storeTask(task)
        XCTAssertNil(try db.setCompleted(task.id, done: true).nextID)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testMonthEndAndLeapYearCorrectionsSurviveAReopen() throws {
        let db = try storage()
        var item = WorkItem(title: "Reconcile statement")
        item.day = try day("2027-01-31")
        item.minute = 600
        item.repetition = .monthly
        XCTAssertEqual(try dates(item, count: 5), ["2027-02-28", "2027-03-31", "2027-04-30", "2027-05-31", "2027-06-30"])
        try db.storeTask(item)
        let id = try XCTUnwrap(db.setCompleted(item.id, done: true).nextID)
        let next = try Database(url: db.url)
        var feb = try XCTUnwrap(next.get(WorkItem.self, id: id))
        XCTAssertEqual(try dates(feb, count: 1), ["2027-03-31"])
        feb.day = try day("2027-02-24")
        XCTAssertEqual(try dates(feb, count: 1), ["2027-03-24"])
        item.day = try day("2024-02-29")
        item.repetition = .yearly
        XCTAssertEqual(try dates(item, count: 5), ["2025-02-28", "2026-02-28", "2027-02-28", "2028-02-29", "2029-02-28"])
    }

    func testMonthPositionsAndWeekdayIntervals() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US")
        var item = WorkItem(title: "Payroll")
        item.day = try day("2027-04-16", in: cal)
        try item.setRecurrence(.monthly, options: Recurrence(month: .firstWeekday))
        XCTAssertEqual(try dates(item, calendar: cal), ["2027-05-03", "2027-06-01", "2027-07-01"])
        try item.setRecurrence(.monthly, options: Recurrence(month: .lastWeekday))
        XCTAssertEqual(try dates(item, calendar: cal), ["2027-05-31", "2027-06-30", "2027-07-30"])
        try item.setRecurrence(.monthly, options: Recurrence(every: 2, month: .lastDay))
        XCTAssertEqual(try dates(item, calendar: cal), ["2027-06-30", "2027-08-31", "2027-10-31"])
        try item.setRecurrence(.weekdays, options: Recurrence(every: 2))
        XCTAssertEqual(try dates(item, calendar: cal), ["2027-04-20", "2027-04-22", "2027-04-26"])
    }

    func testSkippedClockShiftsOnlyOneCopyAndFallBackKeepsTheFirstInstant() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var t = WorkItem(title: "Clock test")
        t.day = try day("2027-03-13", in: cal)
        t.deadline = try day("2027-03-14", in: cal)
        t.minute = 150
        t.repetition = .daily
        let forecast = try t.upcomingRepeats(calendar: cal)
        XCTAssertEqual(forecast.map(\.minute), [180, 150, 150])
        XCTAssertEqual(forecast.map(\.adjustedTime), [true, false, false])
        XCTAssertEqual(forecast.first?.deadline, try day("2027-03-15", in: cal))
        t.day = try day("2027-11-06", in: cal)
        t.minute = 90
        let fall = try XCTUnwrap(t.upcomingRepeats(calendar: cal).first)
        let instant = try XCTUnwrap(Planner(calendar: cal).date(on: fall.day, minute: XCTUnwrap(fall.minute)))
        XCTAssertEqual(cal.timeZone.secondsFromGMT(for: instant), -7 * 3600)
    }

    func testPreviewAndActualRepeatAgreeAndStopOnCount() throws {
        let db = try storage()
        var t = WorkItem(title: "One cycle")
        t.day = try day("2027-01-25")
        t.deadline = try day("2027-01-27")
        t.minute = 590
        t.reminder = 10
        t.steps = [Step(title: "Review")]
        t.steps[0].isDone = true
        try t.setRecurrence(.weekly, options: Recurrence(every: 2, weekdays: [.wed, .fri], remaining: 4))
        try db.storeTask(t)
        let preview = try t.upcomingRepeats(count: 4)
        XCTAssertEqual(preview.count, 3)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        for (offset, date) in preview.enumerated() {
            let current = try db.setCompleted(t.id, done: true)
            let id = try XCTUnwrap(current.nextID)
            try db.setCompleted(t.id, done: false)
            XCTAssertEqual(try db.setCompleted(t.id, done: true).nextID, id)
            let next = try XCTUnwrap(db.get(WorkItem.self, id: id))
            XCTAssertEqual(next.recurrence?.remaining, 3 - offset)
            XCTAssertEqual(next.day, date.day)
            XCTAssertEqual(next.deadline, date.deadline)
            XCTAssertEqual(next.minute, date.minute)
            XCTAssertEqual(next.reminder, 10)
            XCTAssertFalse(next.steps[0].isDone)
            XCTAssertNotEqual(next.steps[0].id, t.steps[0].id)
            t = next
        }
        XCTAssertNil(try db.setCompleted(t.id, done: true).nextID)
        XCTAssertEqual(try db.all(WorkItem.self).count, 4)
    }

    func testOfflineCompletionsShareOneSuccessorAndStableChecklist() throws {
        let first = try storage(), second = try storage()
        var task = WorkItem(title: "매일 점검")
        task.id = try XCTUnwrap(UUID(uuidString: "65008872-0464-4BFD-AEDF-CF86AD3A68CB"))
        task.day = try day("2027-02-01")
        task.steps = [Step(title: "확인"), Step(title: "확인")]
        task.steps[0].id = try XCTUnwrap(UUID(uuidString: "FAA4D874-E2EB-4E0A-AF72-AAA4D37F2244"))
        task.steps[0].isDone = true
        try task.setRecurrence(.daily, options: Recurrence(basis: .completion))
        try first.storeTask(task)
        try second.storeTask(task)
        // Different completion dates remain reviewable as edits to one task.
        let a = try first.setCompleted(task.id, done: true, at: day("2027-02-01"))
        let b = try second.setCompleted(task.id, done: true, at: day("2027-02-02"))
        let childID = try XCTUnwrap(a.nextID)
        XCTAssertEqual(childID, b.nextID)
        XCTAssertEqual(childID.uuidString, "C888BBCA-B955-80AA-BE54-3F8AA4F6B45E")
        let left = try XCTUnwrap(first.get(WorkItem.self, id: childID))
        let right = try XCTUnwrap(second.get(WorkItem.self, id: childID))
        XCTAssertEqual(left.day, try day("2027-02-02"))
        XCTAssertEqual(right.day, try day("2027-02-03"))
        XCTAssertEqual(left.steps, right.steps)
        XCTAssertEqual(left.steps[0].id.uuidString, "5E554755-4894-804D-90AD-A3695D4C6531")
        XCTAssertEqual(Set(left.steps.map(\.id)).count, 2)
        XCTAssertTrue(left.steps.allSatisfy { !$0.isDone })
        XCTAssertEqual(try first.all(WorkItem.self).count, 2)
        XCTAssertEqual(try second.all(WorkItem.self).count, 2)
    }

    func testEarlySuccessorIsNeverOverwrittenOrClaimedByUndo() throws {
        let first = try storage(), second = try storage()
        var task = WorkItem(title: "Service filter")
        try task.setRecurrence(.monthly)
        try first.storeTask(task)
        try second.storeTask(task)
        let done = try first.setCompleted(task.id, done: true)
        let id = try XCTUnwrap(done.nextID)
        var early = try XCTUnwrap(first.get(WorkItem.self, id: id))
        early.title = "Already edited on another device"
        try second.storeTask(early)
        XCTAssertThrowsError(try Triage(database: second).toggle(task))
        XCTAssertEqual(try second.get(WorkItem.self, id: id), early)
        XCTAssertNil(try second.get(WorkItem.self, id: task.id)?.completedAt)
        XCTAssertNil(try second.get(WorkItem.self, id: task.id)?.nextID)
        try second.storeTask(done)
        try second.setCompleted(task.id, done: false)
        XCTAssertEqual(try second.setCompleted(task.id, done: true).nextID, id)
        XCTAssertEqual(try second.get(WorkItem.self, id: id), early)
        XCTAssertEqual(try second.all(WorkItem.self).count, 2)
    }

    func testPreviousRandomSuccessorIDRemainsAuthoritativeEvenIfRemoved() throws {
        let db = try storage()
        var task = WorkItem(title: "Existing series")
        try task.setRecurrence(.weekly)
        let legacy = WorkItem(title: "Prior successor")
        task.nextID = legacy.id
        try db.storeTask(task)
        try db.storeTask(legacy)
        try db.delete(WorkItem.self, id: legacy.id)
        XCTAssertEqual(try db.setCompleted(task.id, done: true).nextID, legacy.id)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testUndoPreservesEditsAndRemovesOnlyTheFreshCopy() throws {
        let db = try storage(), triage = Triage(database: db)
        var t = WorkItem(title: "Do the thing")
        t.day = try day("2027-06-03")
        try t.setRecurrence(.weekly, options: Recurrence(every: 3, basis: .completion, remaining: 2))
        try db.storeTask(t)
        let first = try triage.toggle(t, now: day("2027-06-15"))
        XCTAssertEqual(first.spawned?.day, try day("2027-07-06"))
        try triage.undo(first)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        XCTAssertEqual(try db.get(WorkItem.self, id: t.id)?.recurrence, t.recurrence)
        let again = try triage.toggle(t)
        XCTAssertEqual(first.spawned?.id, again.spawned?.id)
        var updated = try XCTUnwrap(again.spawned)
        updated.title = "Keep this change"
        try db.storeTask(updated)
        XCTAssertThrowsError(try triage.undo(again))
        XCTAssertEqual(try db.get(WorkItem.self, id: updated.id)?.title, updated.title)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testPlainPresetEncodingAndArchiveRoundTrip() throws {
        let db = try storage()
        var t = WorkItem(title: "기록")
        t.day = try day("2028-01-31")
        t.repetition = .monthly
        let old = try Database.encoder().encode(t)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("recurrence"))
        XCTAssertEqual(try Database.decoder().decode(WorkItem.self, from: old).repetition, .monthly)
        try t.setRecurrence(.monthly, options: Recurrence(until: try day("2028-05-31")))
        try db.storeTask(t)
        let id = try XCTUnwrap(db.setCompleted(t.id, done: true).nextID)
        for format in [ArchiveFormat.csv, .json] {
            let target = try storage()
            let bytes = try ArchiveIO.export(format, from: db)
            let plan = try ArchiveIO.preview(bytes, format: format, in: target)
            XCTAssertEqual(plan.additions, 2)
            try plan.merge()
            let feb = try XCTUnwrap(target.get(WorkItem.self, id: id))
            XCTAssertEqual(try dates(feb), ["2028-03-31", "2028-04-30", "2028-05-31"])
            XCTAssertEqual(try ArchiveIO.preview(bytes, format: format, in: target).additions, 0)
        }
    }

    func testInvalidCombinationsNeverWriteAndBoundsAreEnforced() throws {
        var t = WorkItem(title: "Malformed")
        XCTAssertThrowsError(try t.setRecurrence(.never, options: Recurrence(every: 2)))
        XCTAssertThrowsError(try t.setRecurrence(.weekly, options: Recurrence(weekdays: [.mon, .mon])))
        XCTAssertThrowsError(try t.setRecurrence(.weekly, options: Recurrence(basis: .completion, weekdays: [.mon])))
        XCTAssertThrowsError(try t.setRecurrence(.daily, options: Recurrence(month: .lastDay)))
        XCTAssertThrowsError(try t.setRecurrence(.monthly, options: Recurrence(every: .max)))
        XCTAssertThrowsError(try t.setRecurrence(.monthly, options: Recurrence(remaining: 0)))
        XCTAssertThrowsError(try t.setRecurrence(.monthly, options: Recurrence(until: Date(), remaining: 1)))
        XCTAssertNil(t.recurrence)
        XCTAssertEqual(t.repetition, .never)
        XCTAssertThrowsError(try t.upcomingRepeats(count: 53))
        t.nextID = UUID()
        XCTAssertThrowsError(try t.setRecurrence(.daily))
        t.nextID = nil
        t.completedAt = Date()
        XCTAssertThrowsError(try t.setRecurrence(.weekly))
    }

    func testSkipUsesExistingTaskAndRetainsProgressAndLinks() throws {
        let db = try storage()
        let prerequisite = WorkItem(title: "Source file")
        try db.storeTask(prerequisite)
        var t = WorkItem(title: "Wednesday review")
        t.day = try day("2027-01-04")
        t.deadline = try day("2027-01-06")
        t.waitsFor = [prerequisite.id]
        t.steps = [Step(title: "Done once"), Step(title: "Later")]
        t.steps[0].isDone = true
        t.minute = 685
        t.reminder = 15
        try t.setRecurrence(.weekly, options: Recurrence(every: 2, weekdays: [.mon, .wed], remaining: 6))
        try db.storeTask(t)
        let note = Note(title: "Unrelated")
        try db.save(note)
        let proposal = try RecurrenceAdvance(task: t, onOrAfter: day("2027-01-20"))
        XCTAssertEqual(proposal.skipped, 3)
        XCTAssertEqual(proposal.after.day, try day("2027-01-20"))
        XCTAssertEqual(proposal.after.deadline, try day("2027-01-22"))
        XCTAssertEqual(proposal.after.steps, t.steps)
        XCTAssertEqual(proposal.after.minute, t.minute)
        XCTAssertEqual(proposal.after.reminder, t.reminder)
        XCTAssertEqual(proposal.after.recurrence?.remaining, 3)
        XCTAssertEqual(proposal.after.waitsFor, [prerequisite.id])
        XCTAssertFalse(proposal.after.isDone)
        XCTAssertEqual(try db.get(WorkItem.self, id: t.id)?.day, t.day)
        try proposal.apply(in: db)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        XCTAssertEqual(try db.get(WorkItem.self, id: t.id)?.day, proposal.after.day)
        XCTAssertThrowsError(try proposal.apply(in: db))
        let last = try RecurrenceAdvance(task: proposal.after, onOrAfter: day("2027-02-02"))
        XCTAssertEqual(last.after.recurrence?.remaining, 1)
        XCTAssertThrowsError(try RecurrenceAdvance(task: last.after))
        XCTAssertThrowsError(try RecurrenceAdvance(task: t, onOrAfter: day("2027-02-04")))
    }

    func testSkipRejectsStaleAndUnplannedSchedules() throws {
        let db = try storage()
        var t = WorkItem(title: "Revisit")
        try t.setRecurrence(.daily)
        XCTAssertThrowsError(try RecurrenceAdvance(task: t))
        t.day = try day("2027-01-31")
        try t.setRecurrence(.monthly, options: Recurrence(basis: .completion))
        XCTAssertThrowsError(try RecurrenceAdvance(task: t))
        try t.setRecurrence(.monthly)
        try db.storeTask(t)
        let move = try RecurrenceAdvance(task: t, onOrAfter: day("2027-03-01"))
        XCTAssertEqual(move.after.day, try day("2027-03-31"))
        t.title = "Keep my newer title"
        try db.storeTask(t)
        XCTAssertThrowsError(try move.apply(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: t.id)?.title, t.title)
        t.nextID = UUID()
        XCTAssertThrowsError(try RecurrenceAdvance(task: t))
    }

    func testRepeatingViewFollowsTheOpenSeriesAndClearsOnStop() throws {
        var rule = TaskViewRule()
        rule.state = .repeating
        var open = WorkItem(title: "Next")
        var older = WorkItem(title: "Reopened predecessor")
        older.nextID = open.id
        older.repetition = .daily
        try open.setRecurrence(.daily, options: Recurrence(remaining: 1))
        let ordinary = WorkItem(title: "Single")
        XCTAssertEqual(rule.filter([open, older, ordinary], projects: [], now: Date()).map(\.id), [open.id])
        try open.setRecurrence(.never)
        XCTAssertTrue(rule.filter([open, older, ordinary], projects: [], now: Date()).isEmpty)
    }

    func testOrdinalWeekdaysWithinTheChosenMonth() throws {
        var task = WorkItem(title: "Editorial meeting")
        task.day = try day("2027-01-12")
        try task.setRecurrence(.monthly, options: Recurrence(weekdays: [.tue], month: .second))
        XCTAssertEqual(try dates(task), ["2027-02-09", "2027-03-09", "2027-04-13"])
        try task.setRecurrence(.monthly, options: Recurrence(every: 2, weekdays: [.fri], month: .last))
        XCTAssertEqual(try dates(task), ["2027-03-26", "2027-05-28", "2027-07-30"])
        try task.setRecurrence(.monthly, options: Recurrence(weekdays: [.sun], month: .fourth))
        XCTAssertEqual(try dates(task), ["2027-02-28", "2027-03-28", "2027-04-25"])
        XCTAssertThrowsError(try task.setRecurrence(.monthly, options: Recurrence(month: .first)))
        XCTAssertThrowsError(try task.setRecurrence(.monthly, options: Recurrence(weekdays: [.mon, .fri], month: .last)))
    }

    func testHalfHourGapAndSkippedCivilDate() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Australia/Lord_Howe"))
        var t = WorkItem(title: "Crossing")
        t.day = try day("2027-10-02", in: cal)
        t.minute = 130
        t.repetition = .daily
        XCTAssertEqual(try t.upcomingRepeats(count: 2, calendar: cal).map(\.minute), [150, 130])
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Apia"))
        t.day = try day("2011-12-29", in: cal)
        t.repetition = .weekly
        XCTAssertEqual(try dates(t, count: 1, calendar: cal), ["2012-01-05"])
        try t.setRecurrence(.weekly, options: Recurrence(weekdays: [.fri, .mon]))
        XCTAssertEqual(try dates(t, count: 2, calendar: cal), ["2012-01-02", "2012-01-06"])
        t.day = try day("2011-10-31", in: cal)
        t.repetition = .monthly
        XCTAssertEqual(try dates(t, calendar: cal), ["2011-11-30", "2011-12-31", "2012-01-31"])
        try t.setRecurrence(.monthly, options: Recurrence(weekdays: [.fri], month: .last))
        XCTAssertEqual(try dates(t, count: 2, calendar: cal), ["2011-11-25", "2011-12-23"])
    }
}
