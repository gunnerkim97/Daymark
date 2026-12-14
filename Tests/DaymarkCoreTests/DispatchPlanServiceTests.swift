import XCTest
@testable import DaymarkCore

final class DispatchPlanServiceTests: XCTestCase {
    private struct Switches: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: [String] = []
    }
    private var day: Date { TaskCapture.date("2029-06-13")! }
    private let planner = Planner()
    private var before: Date { planner.addingDays(-1, to: day) }
    private func minute(_ value: Int) -> Date { planner.date(on: day, minute: value)! }

    private func db() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Dispatch.sqlite"))
    }

    private func trip(_ db: Database) throws -> DispatchPlan {
        var first = WorkItem(title: "Photo pickup")
        first.duration = 15
        first.createdAt = before
        first.reminder = 10
        try db.storeTask(first)
        var second = WorkItem(title: "Deliver print")
        second.duration = 10
        second.day = day
        second.createdAt = before
        second.waitsFor = [first.id]
        try db.storeTask(second)
        let printer = ErrandStop(place: "Private photo booth", first: .init(570, 700), taskID: first.id)
        let cafe = ErrandStop(place: "Unlinked cafe", service: 5, after: printer.id)
        let editor = ErrandStop(place: "Newspaper", service: 10, after: cafe.id, taskID: second.id)
        let plan = DispatchPlan(title: "Daily run", day: day, origin: "Studio", leave: 540, due: 695,
                                defaultTravel: 10, stops: [editor, printer, cafe])
        return try ErrandService(database: db).save(plan)
    }

    private func review(_ plan: DispatchPlan, _ db: Database, calendar: [WorkItem] = []) throws -> ErrandReview {
        let report = try plan.solve(tasks: db.all(WorkItem.self), calendarBlocks: calendar)
        let route = try XCTUnwrap(report.best)
        return try ErrandService(database: db).review(plan, route: route, calendarBlocks: calendar, now: before)
    }

    func testNewTripKeepsTravelAndStopOrderButLeavesPrivateStateOnTheOriginal() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let initial = try trip(db)
        var edited = initial
        edited.stops[1].second = .init(760, 810)
        edited.useWorkHours = false
        edited.waitLimit = 50
        edited.destination = "Office"
        edited.travel = [.init(from: nil, to: edited.stops[1].id, minutes: 9),
                         .init(from: edited.stops[1].id, to: edited.stops[2].id, minutes: 4),
                         .init(from: edited.stops[0].id, to: nil, minutes: 8)]
        let source = try service.share(true, plan: service.save(edited, replacing: initial))
        let receipt = try service.reserve(review(source, db), now: before)
        let original = try service.mark(receipt, visit: receipt.stops[1].id, done: true)
        let rows = try db.all(WorkItem.self)
        let later = planner.addingDays(3, to: day)
        let copy = try original.newDraft(on: later)
        XCTAssertEqual(try db.all(DispatchPlan.self), [original])
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertNotEqual(copy.revision, original.revision)
        XCTAssertTrue(Set(copy.stops.map(\.id)).isDisjoint(with: original.stops.map(\.id)))
        XCTAssertEqual(copy.day, later)
        XCTAssertEqual(copy.waitLimit, 50)
        XCTAssertEqual(copy.destination, "Office")
        XCTAssertFalse(copy.useWorkHours)
        XCTAssertFalse(copy.shareCounts)
        XCTAssertNil(copy.booking)
        XCTAssertEqual(copy.stops[1].second, original.stops[1].second)
        XCTAssertTrue(copy.stops.allSatisfy { $0.taskID == nil })
        let route = try XCTUnwrap(copy.solve(tasks: rows).best)
        XCTAssertEqual(route.order, [copy.stops[1].id, copy.stops[2].id, copy.stops[0].id])
        XCTAssertEqual(route.defaults, 1)
        XCTAssertEqual(route.travel, 9 + 4 + 10 + 8)
        try service.save(copy)
        XCTAssertEqual(try db.all(WorkItem.self), rows)
        XCTAssertEqual(try db.get(DispatchPlan.self, id: original.id), original)
        XCTAssertEqual(try service.counts().trips, 1)
    }

    func testPartitionCoversTheTripExactlyOnceAndReleaseRestoresBothFlexibleDays() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let plan = try trip(db)
        let original = try db.all(WorkItem.self).sorted { $0.title < $1.title }
        let preview = try review(plan, db)
        XCTAssertEqual(preview.blocks.map(\.start), [540,570,585,610,620])
        XCTAssertEqual(preview.blocks.map(\.end), [570,585,610,620,630])
        XCTAssertEqual(preview.blocks.compactMap(\.existing).map(\.title), ["Photo pickup","Deliver print"])
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        let saved = try service.reserve(preview, now: before)
        XCTAssertThrowsError(try service.reserve(preview, now: before))
        let again = try Database(url: db.url)
        XCTAssertEqual(try again.get(DispatchPlan.self, id: plan.id), saved)
        let tasks = try again.all(WorkItem.self)
        let agenda = planner.day(day, tasks: tasks)
        XCTAssertEqual(agenda.bookedMinutes, preview.route.duration)
        XCTAssertEqual(agenda.conflictMinutes, 0)
        XCTAssertEqual(tasks.filter { $0.tags.contains("dispatch") }.map(\.title), Array(repeating: "Time away", count: 3))
        XCTAssertEqual(tasks.first { $0.title == "Photo pickup" }?.reminder, 10)
        XCTAssertEqual(tasks.first { $0.title == "Photo pickup" }?.minute, 570)
        XCTAssertEqual(agenda.freeSlots(in: 520..<660), [520..<540,630..<660])
        XCTAssertThrowsError(try service.save(saved, replacing: saved))
        let released = try ErrandService(database: again).release(saved)
        XCTAssertNil(released.booking)
        XCTAssertEqual(try db.all(WorkItem.self).sorted { $0.title < $1.title }, original)
        XCTAssertThrowsError(try service.release(saved))
    }

    func testUnlinkedTripsCreateOneGenericTaskAndNoCalendarDetails() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let plan = try service.save(.init(title: "Trip", day: day, origin: "Studio", leave: 540,
                                          defaultTravel: 10, stops: [.init(place: "Private lab"), .init(place: "Private print")]))
        let span = CalendarBusySpan(key: "SECRET EVENT", title: "Private calendar", start: minute(700), end: minute(745), allDay: false)
        let calendar = span.blocks(in: .init(start: day, duration: 86400), showTitles: true)
        let preview = try review(plan, db, calendar: calendar)
        XCTAssertEqual(preview.blocks.count, 1)
        XCTAssertThrowsError(try service.reserve(preview, now: before))
        let saved = try service.reserve(preview, calendarBlocks: calendar, now: before)
        let json = String(decoding: try Database.encoder().encode(saved), as: UTF8.self)
        XCTAssertFalse(json.contains("Private calendar"))
        XCTAssertFalse(json.contains("SECRET EVENT"))
        XCTAssertFalse(json.contains(calendar[0].id.uuidString))
        let task = try XCTUnwrap(db.all(WorkItem.self).first)
        XCTAssertEqual(task.title, "Time away")
        XCTAssertEqual(task.duration, 60)
        let exported = try CalendarTaskExport.document(tasks: [task], includeNotes: true)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("Private"))
        try service.remove(saved)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), task)
    }

    func testSecondWriterTaskEditAndRevertStaleTheApproval() throws {
        let db = try db()
        let plan = try trip(db)
        let other = try Database(url: db.url)
        let preview = try review(plan, db)
        let first = try XCTUnwrap(preview.blocks.compactMap(\.existing).first)
        var edited = first
        edited.title = "A different assignment"
        try other.storeTask(edited)
        try other.storeTask(first)
        XCTAssertThrowsError(try ErrandService(database: db).reserve(preview, now: before))
        XCTAssertEqual(try db.get(DispatchPlan.self, id: plan.id), plan)
        XCTAssertTrue(try db.all(WorkItem.self).allSatisfy { $0.minute == nil })
    }

    func testStaleTripNewMeetingCalendarDayPassedAndRuleChangeAllBlockWrite() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let plan = try trip(db)
        let preview = try review(plan, db)
        XCTAssertThrowsError(try service.reserve(preview, now: minute(540).addingTimeInterval(1)))
        var region = Calendar(identifier: .gregorian)
        region.timeZone = TimeZone(secondsFromGMT: Calendar.current.timeZone.secondsFromGMT() == 0 ? 3600 : 0)!
        XCTAssertThrowsError(try service.reserve(preview, planner: Planner(calendar: region), now: before))
        let event = CalendarBusySpan(key: "A", start: minute(555), end: minute(565), allDay: false)
        let overlay = event.blocks(in: .init(start: day, duration: 86400))
        XCTAssertThrowsError(try service.reserve(preview, calendarBlocks: overlay, now: before))
        var local = WorkItem(title: "Changed meeting")
        local.day = day
        local.minute = 590
        let other = try Database(url: db.url)
        try other.storeTask(local)
        XCTAssertThrowsError(try service.reserve(preview, now: before))
        try other.delete(WorkItem.self, id: local.id)
        try other.save(WorkHours())
        XCTAssertThrowsError(try service.reserve(preview, now: before))
        try other.delete(WorkHours.self, id: WorkHours.recordID)
        var next = plan
        next.title = "Reworded"
        let edited = try ErrandService(database: other).save(next, replacing: plan)
        XCTAssertThrowsError(try service.reserve(preview, now: before))
        XCTAssertThrowsError(try service.save(plan, replacing: plan))
        XCTAssertThrowsError(try service.remove(plan))
        XCTAssertEqual(try db.get(DispatchPlan.self, id: plan.id), edited)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testReleaseProtectsNewLinksAndRollsBackTheEntireGroup() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let plan = try trip(db)
        let saved = try service.reserve(review(plan, db), now: before)
        let snapshot = try db.all(WorkItem.self)
        let generic = try XCTUnwrap(snapshot.first { $0.tags.contains("dispatch") })
        var note = Note(title: "Current note")
        note.taskID = generic.id
        try db.save(note)
        XCTAssertThrowsError(try service.release(saved))
        XCTAssertEqual(try db.all(WorkItem.self), snapshot)
        XCTAssertEqual(try db.get(DispatchPlan.self, id: plan.id), saved)
        try db.delete(Note.self, id: note.id)
        var edited = generic
        edited.notes = "Preserve me"
        try db.storeTask(edited)
        XCTAssertThrowsError(try service.release(saved))
        XCTAssertEqual(try db.get(WorkItem.self, id: generic.id), edited)
        XCTAssertEqual(try db.all(WorkItem.self).count, 5)
    }

    func testGeneratedTaskUndoAndLinkedReservationBothProtectNewDependents() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let draft = try trip(db)
        let id = try XCTUnwrap(draft.stops.compactMap(\.taskID).first)
        XCTAssertThrowsError(try Triage(database: db).ensureUnlinked([id]))
        let saved = try service.reserve(review(draft, db), now: before)
        var follow = WorkItem(title: "Collect more photos")
        follow.day = day
        follow.minute = 730
        follow.waitsFor = [id]
        try db.storeTask(follow)
        let initial = try db.all(WorkItem.self)
        XCTAssertThrowsError(try service.release(saved))
        XCTAssertEqual(try db.get(DispatchPlan.self, id: saved.id), saved)
        XCTAssertEqual(try db.all(WorkItem.self), initial)
        try db.delete(WorkItem.self, id: follow.id)
        let released = try service.release(saved)
        XCTAssertNil(released.booking)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testVisitedOrderAndLiveCountConsentAreIndependentOfTaskCompletion() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let plan = try trip(db)
        let saved = try service.reserve(review(plan, db), now: before)
        let rows = try XCTUnwrap(saved.booking?.route.visits)
        XCTAssertEqual(try service.counts().trips, 0)
        let shared = try service.share(true, plan: saved)
        XCTAssertEqual(try service.counts().visitsLeft, 3)
        XCTAssertThrowsError(try service.mark(shared, visit: rows[1].id, done: true))
        let first = try service.mark(shared, visit: rows[0].id, done: true)
        XCTAssertEqual(first.booking?.next?.id, rows[1].id)
        XCTAssertTrue(try db.all(WorkItem.self).allSatisfy { !$0.isDone })
        XCTAssertThrowsError(try service.mark(shared, visit: rows[0].id, done: true))
        XCTAssertEqual(try service.counts().visitsLeft, 2)
        XCTAssertThrowsError(try service.release(first))
        let reverted = try service.mark(first, visit: rows[0].id, done: false)
        let hidden = try service.share(false, plan: reverted)
        XCTAssertEqual(try service.counts().reserved, 0)
        try service.release(hidden)
    }

    func testDisabledModulesAndDeletedTaskPreventStaleApprovals() throws {
        let db = try db()
        let service = ErrandService(database: db)
        let plan = try trip(db)
        let approved = try review(plan, db)
        var visibility = Switches()
        for module in ["tasks", "planner", "dispatch"] {
            visibility.disabled = [module]
            try db.save(visibility)
            XCTAssertThrowsError(try service.reserve(approved, now: before))
        }
        XCTAssertThrowsError(try service.counts())
        XCTAssertThrowsError(try service.remove(plan))
        XCTAssertThrowsError(try service.share(true, plan: plan))
        visibility.disabled = []
        try db.save(visibility)
        let task = try XCTUnwrap(plan.stops.compactMap(\.taskID).first)
        try db.delete(WorkItem.self, id: task)
        XCTAssertThrowsError(try service.reserve(approved, now: before))
        XCTAssertThrowsError(try service.save(plan, replacing: plan))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        XCTAssertNil(try db.get(DispatchPlan.self, id: plan.id)?.booking)
    }
}
