import XCTest
@testable import DaymarkCore

final class PlanBServiceTests: XCTestCase {
    private let day = TaskCapture.date("2029-06-13")!
    private struct Switches: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled = [String]()
    }
    private func at(_ minute: Int) -> Date { Planner().date(on: day, minute: minute)! }
    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Comparison.sqlite"))
    }
    private func review(_ plan: PlanB, _ db: Database, blocks: [WorkItem] = []) throws -> PlanBReview {
        let result = try PlanBInputs(database: db, calendarBlocks: blocks).compare(plan, now: day)
        let option = try XCTUnwrap(result.options.first)
        return try PlanBService(database: db).review(plan, action: .reserve(option), calendarBlocks: blocks, now: day)
    }

    func testReserveOnlyCommonWorkThenRecheckOneConfirmedTime() throws {
        let db = try database(), service = PlanBService(database: db)
        let plan = try service.save(.morning(day: day))
        let preview = try review(plan, db)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertEqual(preview.slots.map(\.start), [540])
        let reserved = try service.apply(preview, now: day)
        XCTAssertThrowsError(try service.apply(preview, now: day))
        XCTAssertThrowsError(try service.save(reserved, replacing: reserved))
        let tasks = try db.all(WorkItem.self)
        XCTAssertEqual(tasks.map(\.title), ["Artwork"])
        XCTAssertEqual(tasks.map(\.minute), [540])
        let receipt = try XCTUnwrap(reserved.reserved.first)
        var task = try XCTUnwrap(db.get(WorkItem.self, id: receipt.taskID))
        let now = at(585)
        XCTAssertThrowsError(try PlanBInputs(tasks: tasks).compare(reserved, now: now))
        task.completedAt = at(570)
        try db.storeTask(task)
        let saved = try XCTUnwrap(Database(url: db.url).get(PlanB.self, id: reserved.id))
        let report = try PlanBInputs(database: db, calendarBlocks: []).compare(saved, now: now)
        let early = try service.review(saved, action: .confirm(report.known[0]), now: now)
        let late = try service.review(saved, action: .confirm(report.known[1]), now: now)
        XCTAssertEqual(early.slots.map(\.start), [630])
        XCTAssertEqual(late.slots.map(\.start), [600])
        let result = try service.apply(early, now: now)
        XCTAssertThrowsError(try service.apply(late, now: now))
        XCTAssertEqual(result.confirmed, 600)
        XCTAssertEqual(try db.all(WorkItem.self).compactMap(\.minute).sorted(), [540,630])
        let released = try service.release(result, now: now)
        XCTAssertEqual(released.reserved, reserved.reserved)
        XCTAssertNil(released.confirmed)
        XCTAssertEqual(try db.all(WorkItem.self), [task])
        XCTAssertThrowsError(try service.release(released, now: now))
        try service.remove(released)
        XCTAssertEqual(try db.all(WorkItem.self), [task])
    }

    func testNoSharedStartCannotReservePartialOrWait() throws {
        let db = try database(), service = PlanBService(database: db)
        var draft = PlanB.morning(day: day, restricted: true)
        let plan = try service.save(draft)
        XCTAssertThrowsError(try review(plan, db))
        draft.decision = 525
        let early = try service.save(draft, replacing: plan)
        XCTAssertThrowsError(try review(early, db))
        let report = try PlanBInputs().compare(early, now: at(525))
        let known = try service.review(early, action: .confirm(report.known[1]), now: at(525))
        let result = try service.apply(known, now: at(525))
        XCTAssertTrue(result.reserved.isEmpty)
        XCTAssertEqual(result.finalBookings.map(\.slot.start), [540,600])
        XCTAssertEqual(try db.all(WorkItem.self).first { $0.minute == 540 }?.title, "Captions")
    }

    func testSecondWriterBusyBlockPlanChangeAndRollback() throws {
        let db = try database(), other = try Database(url: db.url), service = PlanBService(database: db)
        let plan = try service.save(.morning(day: day))
        let preview = try review(plan, db)
        var meeting = WorkItem(title: "Private appointment")
        meeting.day = day
        meeting.minute = 635
        try other.storeTask(meeting)
        XCTAssertThrowsError(try service.apply(preview, now: day))
        XCTAssertEqual(try db.all(WorkItem.self).map(\.id), [meeting.id])
        XCTAssertEqual(try db.get(PlanB.self, id: plan.id), plan)
        try other.delete(WorkItem.self, id: meeting.id)
        var revised = plan
        revised.busy.append(.init(544,548))
        let updated = try PlanBService(database: other).save(revised, replacing: plan)
        XCTAssertThrowsError(try service.apply(preview, now: day))
        XCTAssertThrowsError(try service.remove(plan))
        XCTAssertThrowsError(try service.save(plan, replacing: plan))
        XCTAssertEqual(try db.get(PlanB.self, id: plan.id), updated)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }

    func testTransactionAbortsAfterOneLinkedEditAndGeneratedInsert() throws {
        let db = try database(), service = PlanBService(database: db)
        var linked = WorkItem(title: "Existing only")
        linked.day = day
        try db.storeTask(linked)
        var draft = PlanB.morning(day: day)
        draft.start = 510
        draft.jobs.insert(.init(task: linked, finishBy: 540), at: 0)
        let plan = try service.save(draft)
        let preview = try review(plan, db)
        XCTAssertEqual(preview.slots.count, 2)
        let original = try db.all(WorkItem.self)
        try db.memorySchema("""
            CREATE TEMP TRIGGER reject_receipt BEFORE INSERT ON records WHEN NEW.kind='planB'
            BEGIN SELECT RAISE(ABORT,'Fixture refused the final receipt'); END
            """)
        XCTAssertThrowsError(try service.apply(preview, now: day))
        XCTAssertEqual(try db.all(WorkItem.self), original)
        XCTAssertEqual(try db.get(PlanB.self, id: plan.id), plan)
        try db.memorySchema("DROP TRIGGER reject_receipt")
        let reserved = try service.apply(preview, now: day)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        try service.release(reserved, now: day)
        XCTAssertEqual(try db.all(WorkItem.self), original)
    }

    func testUnbookedTaskVersionCalendarAndTimeInvalidateApproval() throws {
        let db = try database(), other = try Database(url: db.url), service = PlanBService(database: db)
        let linked = WorkItem(title: "Caption revisions")
        try db.storeTask(linked)
        var draft = PlanB.morning(day: day)
        draft.jobs[1] = .init(task: linked, finishBy: 660)
        let plan = try service.save(draft)
        let preview = try review(plan, db)
        XCTAssertFalse(String(decoding: try Database.encoder().encode(plan), as: UTF8.self).contains(linked.title))
        var changed = linked
        changed.notes = "Transient"
        try other.storeTask(changed)
        try other.storeTask(linked)
        XCTAssertThrowsError(try service.apply(preview, now: day))
        let fresh = try review(plan, db)
        let block = CalendarBusySpan(key: "calendar-account", title: "Outside appointment", start: at(548), end: at(554))
            .blocks(in: DateInterval(start: day, duration: 86_400), showTitles: true)
        XCTAssertThrowsError(try service.apply(fresh, calendarBlocks: block, now: day))
        XCTAssertThrowsError(try service.apply(fresh, now: at(540).addingTimeInterval(1)))
        var region = Calendar(identifier: .gregorian)
        region.timeZone = TimeZone(secondsFromGMT: 18_000)!
        XCTAssertThrowsError(try service.apply(fresh, planner: Planner(calendar: region), now: day))
        try other.save(WorkHours())
        XCTAssertThrowsError(try service.apply(fresh, now: day))
        XCTAssertTrue(try db.all(WorkItem.self).allSatisfy { $0.minute == nil })
    }

    func testChangedAppointmentBeforeResolutionAndNoCalendarDataSaved() throws {
        let db = try database(), service = PlanBService(database: db)
        let plan = try service.save(.morning(day: day))
        let reserved = try service.apply(review(plan, db), now: day)
        let report = try PlanBInputs(database: db, calendarBlocks: []).compare(reserved, now: day)
        let review = try service.review(reserved, action: .confirm(report.known[0]), now: day)
        let overlays = CalendarBusySpan(key: "account-identifier", title: "Calendar text", start: at(638), end: at(657))
            .blocks(in: DateInterval(start: day, duration: 86_400), showTitles: true)
        XCTAssertThrowsError(try service.apply(review, calendarBlocks: overlays, now: day))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        XCTAssertThrowsError(try service.review(reserved, action: .confirm(report.known[0]), calendarBlocks: overlays, now: day))
        let exact = CalendarBusySpan(key: "account-identifier", title: "Calendar text", start: at(600), end: at(630))
            .blocks(in: DateInterval(start: day, duration: 86_400), showTitles: true)
        let checked = try service.review(reserved, action: .confirm(report.known[0]), calendarBlocks: exact, now: day)
        XCTAssertEqual(checked.matchingCalendarTimes, [600])
        let result = try service.apply(checked, calendarBlocks: exact, now: day)
        let text = String(decoding: try Database.encoder().encode(result), as: UTF8.self)
        XCTAssertFalse(text.contains("Calendar text"))
        XCTAssertFalse(text.contains("account-identifier"))
        XCTAssertFalse(text.contains(exact[0].id.uuidString))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testReleaseAndBackupProtectNewLinksAndEditedRows() throws {
        let db = try database(), service = PlanBService(database: db)
        let plan = try service.save(.morning(day: day))
        let reserved = try service.apply(review(plan, db), now: day)
        let file = db.url.deletingLastPathComponent().appendingPathComponent("Backup.sqlite")
        try db.backup(to: file)
        let restored = try Database(url: file)
        XCTAssertEqual(try restored.get(PlanB.self, id: plan.id), reserved)
        try PlanBService(database: restored).release(reserved, now: day)
        XCTAssertTrue(try restored.all(WorkItem.self).isEmpty)
        XCTAssertEqual(BackupCategory(kind: PlanB.kind), .planB)
        XCTAssertNil(BackupCategory.planB.portable)
        var work = try XCTUnwrap(db.all(WorkItem.self).first)
        var note = Note(title: "New note")
        note.taskID = work.id
        try db.save(note)
        XCTAssertThrowsError(try service.release(reserved, now: day))
        try db.delete(Note.self, id: note.id)
        work.title = "Edited elsewhere"
        try db.storeTask(work)
        XCTAssertThrowsError(try service.release(reserved, now: day))
        XCTAssertEqual(try db.get(PlanB.self, id: plan.id), reserved)
        XCTAssertEqual(try db.all(WorkItem.self), [work])
    }

    func testWeeklyCheckInAndCopyKeepReservationsSeparate() throws {
        let db = try database(), service = PlanBService(database: db)
        var draft = PlanB.morning(day: day)
        let linked = WorkItem(title: "Linked caption draft")
        try db.storeTask(linked)
        draft.jobs[1] = .init(task: linked, finishBy: 660)
        let original = try service.save(draft)
        let reserved = try service.apply(review(original, db), now: day)
        let week = Planner().addingDays(7, to: day)
        let copy = reserved.copy(on: week)
        XCTAssertNotEqual(copy.id, reserved.id)
        XCTAssertEqual(copy.alternatives, reserved.alternatives)
        XCTAssertEqual(copy.busy.map(\.start), reserved.busy.map(\.start))
        XCTAssertEqual(copy.jobs.map(\.title), ["Artwork", ""])
        XCTAssertTrue(copy.jobs.allSatisfy { $0.taskID == nil })
        XCTAssertTrue(Set(copy.jobs.map(\.id)).isDisjoint(with: reserved.jobs.map(\.id)))
        XCTAssertFalse(copy.booked)
        XCTAssertThrowsError(try service.save(copy))
        XCTAssertFalse(original.followUpDue(now: week))
        XCTAssertFalse(reserved.followUpDue(now: week.addingTimeInterval(-1)))
        XCTAssertTrue(reserved.followUpDue(now: week))
        XCTAssertThrowsError(try service.reflect(reserved, response: .waited, now: day))
        let answered = try service.reflect(reserved, response: .started, now: week)
        XCTAssertFalse(answered.followUpDue(now: week))
        XCTAssertEqual(try Database(url: db.url).get(PlanB.self, id: answered.id)?.reflection, .started)
        XCTAssertThrowsError(try service.reflect(reserved, response: .skipped, now: week))
        XCTAssertThrowsError(try service.reflect(answered, response: .skipped, now: week))
        XCTAssertEqual(try db.all(WorkItem.self).compactMap(\.minute), [540])
    }

    func testApprovalProtectsEveryWitnessAndLinkedEstimate() throws {
        let db = try database(), service = PlanBService(database: db)
        var original = PlanB.morning(day: day)
        var first = WorkItem(title: "Private later")
        first.reminder = 5
        try db.storeTask(first)
        original.jobs[0] = .init(task: first, finishBy: 630)
        let plan = try service.save(original)
        let report = try service.compare(plan, now: day)
        let real = report.options[0]
        let forged = PlanBOption(prefix: real.prefix, outcomes: [real.outcomes[0]])
        XCTAssertThrowsError(try service.review(plan, action: .reserve(forged), now: day))
        let preview = try review(plan, db)
        XCTAssertEqual(preview.reminders[plan.jobs[0].id], 5)
        let result = try service.apply(preview, now: day)
        XCTAssertEqual(try db.get(WorkItem.self, id: first.id)?.reminder, 5)
        let restored = try service.release(result, now: day)
        XCTAssertFalse(restored.booked)
        XCTAssertNil(try db.get(WorkItem.self, id: first.id)?.day)
        first.duration = 60
        try db.storeTask(first)
        XCTAssertThrowsError(try service.compare(restored, now: day))
    }

    func testPrivateMalformedAndOvernightChoicesAreRejectedBeforeWriting() throws {
        let db = try database(), service = PlanBService(database: db)
        let base = PlanB.morning(day: day)
        var changes = [PlanB]()
        var bad = base
        bad.title = " "
        changes.append(bad)
        bad = base
        bad.alternatives = [600,600]
        changes.append(bad)
        bad = base
        bad.alternatives = [580,600]
        changes.append(bad)
        bad = base
        bad.eventDuration = Int.max
        changes.append(bad)
        bad = base
        bad.gap = -1
        changes.append(bad)
        bad = base
        bad.end = 1441
        changes.append(bad)
        bad = base
        bad.jobs[0].excluded.insert(541)
        changes.append(bad)
        bad = base
        bad.busy = [.init(200,110)]
        changes.append(bad)
        bad = base
        bad.jobs[1] = bad.jobs[0]
        changes.append(bad)
        bad = base
        bad.jobs[1].taskID = UUID()
        changes.append(bad)
        for draft in changes { XCTAssertThrowsError(try service.save(draft)) }
        XCTAssertTrue(try db.all(PlanB.self).isEmpty)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }

    func testPrivateFocusHoldAndDisableAlwaysFailClosed() throws {
        let db = try database(), service = PlanBService(database: db)
        var linked = WorkItem(title: "Linked task")
        try db.storeTask(linked)
        var draft = PlanB.morning(day: day)
        draft.jobs[0] = .init(task: linked, finishBy: 630)
        let plan = try service.save(draft)
        let preview = try review(plan, db)
        var switches = Switches()
        for key in ["tasks", "planner", "planB"] {
            switches.disabled = [key]
            try db.save(switches)
            XCTAssertThrowsError(try service.apply(preview, now: day))
            XCTAssertThrowsError(try review(plan, db))
        }
        XCTAssertThrowsError(try service.remove(plan))
        try db.delete(Switches.self, id: switches.id)
        var timer = FocusSession(task: linked, minutes: 25, now: day)
        try db.save(timer)
        XCTAssertThrowsError(try service.apply(preview, now: day))
        timer.pause(at: day.addingTimeInterval(10))
        try db.save(timer)
        XCTAssertThrowsError(try service.apply(preview, now: day))
        try db.delete(FocusSession.self, id: timer.id)
        let policy = MemoryPolicy().excluding(.init(linked))
        XCTAssertTrue(PlanBInputs(tasks: [linked], policy: policy).candidates(on: day).isEmpty)
        try db.save(policy)
        XCTAssertThrowsError(try review(plan, db))
        try db.delete(MemoryPolicy.self, id: policy.id)
        for tag in ["#Private", "비공개", "no-memory"] {
            linked.tags = [tag]
            try db.storeTask(linked)
            XCTAssertThrowsError(try review(plan, db)) { error in
                XCTAssertFalse(error.localizedDescription.contains(linked.title))
            }
        }
        linked.tags = []
        XCTAssertTrue(PlanBInputs(tasks: [linked], protecting: [linked.id]).candidates(on: day).isEmpty)
        linked.progress = .hold
        XCTAssertTrue(PlanBInputs(tasks: [linked]).candidates(on: day).isEmpty)
        XCTAssertEqual(try db.get(PlanB.self, id: plan.id), plan)
    }
}
