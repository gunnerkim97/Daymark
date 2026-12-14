import XCTest
@testable import DaymarkCore

final class DaysTogetherServiceTests: XCTestCase {
    private struct Preferences: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: Set<String>
    }
    let planner = Planner()
    var now: Date { TaskCapture.date("2024-02-28")! }

    func fixture() throws -> (Database, TogetherPlan, WorkItem) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("fixture.sqlite"))
        var plan = TogetherPlan.sixDays(after: now)
        plan.title = "가족과 함께"
        plan.pins = [.init(start: plan.first), .init(start: planner.addingDays(2, to: plan.first), preferred: true)]
        let saved = try TogetherService(database).save(plan, replacing: nil)
        var task = WorkItem(title: "Align supplies")
        task.day = planner.addingDays(4, to: plan.first)
        task.createdAt = now
        try database.save(task)
        return (database, saved, task)
    }

    func testCivilPinsRoundTripAndBudgetGuardChangedLengthAndStaleEditors() throws {
        let (db, plan, _) = try fixture()
        let service = TogetherService(db)
        let text = String(decoding: try Database.encoder().encode(plan), as: UTF8.self)
        XCTAssertTrue(text.contains("2024-02-29"))
        XCTAssertTrue(text.contains("2024-03-02"))
        XCTAssertEqual(try db.get(TogetherPlan.self, id: plan.id), plan)
        var draft = plan
        draft.length = 3
        XCTAssertThrowsError(try service.save(draft, replacing: plan))
        draft.length = 4
        draft.first = planner.addingDays(1, to: plan.first)
        XCTAssertThrowsError(try service.save(draft, replacing: plan))
        draft = plan
        draft.people[1].allowance = 0
        let saved = try service.save(draft, replacing: plan)
        XCTAssertNotEqual(saved.revision, plan.revision)
        XCTAssertEqual(saved.pins, plan.pins)
        XCTAssertThrowsError(try service.save(plan, replacing: plan))
        XCTAssertThrowsError(try service.remove(plan))
        let restored = try service.save(plan, replacing: saved)
        XCTAssertThrowsError(try service.remove(plan))
        try service.remove(restored)
        XCTAssertEqual(try db.all(TogetherPlan.self).count, 0)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testAggregateOptInAndDisabledAccess() throws {
        let (db, plan, _) = try fixture()
        let service = TogetherService(db)
        XCTAssertEqual(try service.sharedCounts(), .init(plans: 0, pins: 0, preferred: 0))
        var sharing = plan
        sharing.shareCounts = true
        let saved = try service.save(sharing, replacing: plan)
        XCTAssertEqual(try service.sharedCounts(), .init(plans: 1, pins: 2, preferred: 1))
        let keys = try JSONSerialization.jsonObject(with: Database.encoder().encode(service.sharedCounts()))
        XCTAssertEqual(Set((keys as? [String:Int] ?? [:]).keys), ["plans","pins","preferred"])
        try db.save(Preferences(disabled: ["tasks"]))
        XCTAssertThrowsError(try service.review(saved, start: saved.pins[1].start, context: .init(), now: now))
        try db.save(Preferences(disabled: ["days"]))
        XCTAssertThrowsError(try service.sharedCounts())
        XCTAssertThrowsError(try service.save(plan, replacing: saved))
        XCTAssertThrowsError(try service.remove(saved))
    }

    func testRecheckedGroupApplicationAndUndoRejectSameContentRewrites() throws {
        let (db, plan, task) = try fixture()
        var another = task
        another.id = UUID()
        another.waitsFor = [task.id]
        another.title = "Collect"
        try db.save(another)
        let other = try Database(url: db.url)
        let service = TogetherService(db)
        let start = plan.pins[1].start
        func review() throws -> TogetherService.Review {
            try service.review(plan, start: start, context: .init(), now: now)
        }
        let first = try review()
        XCTAssertEqual(first.moves.changes.count, 2)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), task)
        try other.save(task)
        XCTAssertThrowsError(try service.apply(first, context: .init(), now: now))
        XCTAssertEqual(try db.get(WorkItem.self, id: another.id), another)
        let receipt = try service.apply(review(), context: .init(), now: now)
        let booked = try XCTUnwrap(db.get(WorkItem.self, id: task.id))
        XCTAssertEqual(booked.day, planner.addingDays(6, to: plan.first))
        XCTAssertEqual(try db.get(WorkItem.self, id: another.id)?.minute, 570)
        XCTAssertThrowsError(try service.undo(receipt, context: .init(covered: [])))
        try service.undo(receipt, context: .init())
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), task)
        XCTAssertEqual(try db.get(WorkItem.self, id: another.id), another)
        let current = try service.apply(review(), context: .init(), now: now)
        try other.save(booked)
        XCTAssertThrowsError(try service.undo(current, context: .init()))
        XCTAssertEqual(try db.get(WorkItem.self, id: another.id)?.minute, 570)
        XCTAssertEqual(try db.get(TogetherPlan.self, id: plan.id), plan)
        XCTAssertNil(try WorkHours.active(in: db))
    }

    func testCalendarFocusHoursAndNewBookingInvalidateReviewOrUndo() throws {
        let (db, plan, task) = try fixture()
        let service = TogetherService(db)
        let start = plan.pins[1].start
        func review() throws -> TogetherService.Review {
            try service.review(plan, start: start, context: .init(), now: now)
        }
        let first = try review()
        let time = planner.addingDays(6, to: plan.first)
        let span = CalendarBusySpan(key: "event", start: time, end: planner.addingDays(1, to: time))
        let context = TogetherContext(busy: span.blocks(in: .init(start: span.start, end: span.end)))
        XCTAssertThrowsError(try service.apply(first, context: context, now: now))
        XCTAssertThrowsError(try service.apply(first, context: .init(), now: time))
        let focus = FocusSession(task: task, minutes: 10, now: now)
        try db.save(focus)
        XCTAssertThrowsError(try service.apply(first, context: .init(), now: now))
        try db.delete(FocusSession.self, id: focus.id)
        let second = try review()
        try db.save(WorkHours())
        XCTAssertThrowsError(try service.apply(second, context: .init(), now: now))
        let receipt = try service.apply(review(), context: .init(), now: now)
        var other = task
        other.id = UUID()
        other.minute = 660
        try db.save(other)
        XCTAssertThrowsError(try service.undo(receipt, context: .init()))
        XCTAssertEqual(try db.get(WorkItem.self, id: other.id), other)
    }

    func testClearAllPreservesOtherRecordsAndRejectsChangesAndStaleUndo() throws {
        let (db, original, task) = try fixture()
        let service = TogetherService(db)
        let other = try Database(url: db.url)
        let initial = try db.all(TogetherPlan.self)
        try TogetherService(other).save(.sixDays(after: now), replacing: nil)
        XCTAssertThrowsError(try service.removeAll(initial))
        let current = try db.all(TogetherPlan.self)
        XCTAssertEqual(current.count, 2)
        let receipt = try service.removeAll(current)
        XCTAssertEqual(try other.all(TogetherPlan.self), [])
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), task)
        try service.undo(receipt)
        XCTAssertEqual(try other.all(TogetherPlan.self).map(\.id), current.map(\.id))
        XCTAssertThrowsError(try service.remove(original))
        let next = try service.removeAll(db.all(TogetherPlan.self))
        let later = try service.save(TogetherPlan(first: now), replacing: nil)
        XCTAssertThrowsError(try service.undo(next))
        XCTAssertEqual(try db.all(TogetherPlan.self), [later])
    }

    func testBackupIncludesPrivatePlansWhileImportLeavesThemOut() throws {
        let (db, original, _) = try fixture()
        let folder = db.url.deletingLastPathComponent()
        let file = folder.appendingPathComponent("private.sqlite")
        for format in [ArchiveFormat.json, .csv] {
            let content = String(decoding: try ArchiveIO.export(format, from: db), as: UTF8.self)
            XCTAssertFalse(content.contains(original.title))
            XCTAssertFalse(content.contains(original.id.uuidString))
        }
        let saved = try BackupFiles.save(from: db, to: file)
        XCTAssertTrue(saved.receiptSaved)
        XCTAssertEqual(saved.report.recovery?.total, 1)
        let status = try BackupStatus(workspace: db.url)
        XCTAssertEqual(status.count(.days), 1)
        XCTAssertEqual(status.receipt?.count(.days), 1)
        XCTAssertNil(BackupCategory.days.portable)
        let destination = try Database(url: folder.appendingPathComponent("merge.sqlite"))
        let checked = try BackupFiles.verify(file, workspace: db.url)
        let preview = try BackupFiles.preview(file, reviewed: checked, in: destination)
        try preview.merge()
        XCTAssertTrue(try destination.all(TogetherPlan.self).isEmpty)
        XCTAssertEqual(try destination.all(WorkItem.self).count, 1)
        try TogetherService(db).remove(original)
        XCTAssertEqual(try BackupStatus(workspace: db.url).changed, [.days])
        let recovered = try Database(url: file)
        XCTAssertEqual(try recovered.get(TogetherPlan.self, id: original.id), original)
    }

    func testDaysOffAreIndependentOfMovesPreserveRulesAndRequireAFreshReview() throws {
        let (db, plan, task) = try fixture()
        let service = TogetherService(db)
        let start = plan.pins[1].start
        let monday = planner.addingDays(2, to: start)
        let tuesday = planner.addingDays(3, to: start)
        func off() throws -> TogetherService.HoursReview {
            try service.reviewHours(plan, start: start, context: .init(), now: now)
        }
        XCTAssertThrowsError(try off())
        var original = WorkHours()
        let special = WorkHoursDay(start: 720, end: 1200, breaks: [.init(start: 780, end: 840)])
        original.exceptions = [.init(date: monday, hours: special)]
        try db.save(original)
        XCTAssertThrowsError(try off())
        let move = try service.review(plan, start: start, context: .init(), now: now)
        _ = try service.apply(move, context: .init(), now: now)
        XCTAssertEqual(try WorkHours.active(in: db), original)
        let first = try off()
        XCTAssertEqual(first.dates, [monday, tuesday])
        XCTAssertThrowsError(try service.applyHours(first, context: .init(covered: []), now: now))
        var other = task
        other.id = UUID()
        try db.save(other)
        XCTAssertThrowsError(try service.applyHours(first, context: .init(), now: now))
        XCTAssertEqual(try WorkHours.active(in: db), original)
        try db.delete(WorkItem.self, id: other.id)
        let receipt = try service.applyHours(off(), context: .init(), now: now)
        let changed = try XCTUnwrap(WorkHours.active(in: db))
        XCTAssertEqual(changed.week, original.week)
        XCTAssertEqual(changed.exceptions.count, 2)
        XCTAssertFalse(changed.hours(on: monday).working)
        XCTAssertFalse(changed.hours(on: tuesday).working)
        XCTAssertEqual(changed.hours(on: monday).breaks, special.breaks)
        XCTAssertEqual(changed.hours(on: monday).start, special.start)
        XCTAssertThrowsError(try off())
        try service.undo(receipt, context: .init())
        XCTAssertEqual(try WorkHours.active(in: db), original)
        let second = try service.applyHours(off(), context: .init(), now: now)
        try db.save(changed)
        XCTAssertThrowsError(try service.undo(second, context: .init()))
        XCTAssertEqual(try WorkHours.active(in: db), changed)
        XCTAssertNotEqual(try db.get(WorkItem.self, id: task.id)?.day, task.day)
        XCTAssertEqual(try db.get(TogetherPlan.self, id: plan.id), plan)
    }
}
