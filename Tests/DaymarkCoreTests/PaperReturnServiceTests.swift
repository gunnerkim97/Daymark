import XCTest
@testable import DaymarkCore

private struct ChecklistPreferences: Record {
    static let kind = "preferences"
    var id = UUID()
    var disabled = [String]()
}

final class PaperReturnServiceTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private var instant: Date { base.addingTimeInterval(3_600) }
    private var now: Date { base.addingTimeInterval(7_200) }

    private func workspace() throws -> (PaperReturnService, [WorkItem]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let db = try Database(url: url.appendingPathComponent("Paper.sqlite"))
        var first = WorkItem(title: "PRIVATE_TASK check the west gallery")
        first.day = Calendar.current.startOfDay(for: base)
        first.deadline = first.day
        first.steps = [Step(title: "PRIVATE_STEP")]
        first.notes = "PRIVATE_NOTE"
        try first.setRecurrence(.daily, options: Recurrence(basis: .completion, remaining: 2))
        try db.storeTask(first)
        try db.storeTask(WorkItem(title: "인쇄물 배달하기"))
        try db.storeTask(WorkItem(title: "Leave the blank item alone"))
        return try (PaperReturnService(database: db), Array(db.all(WorkItem.self).reversed()))
    }

    private func prepared() throws -> (PaperReturnService, [WorkItem], PaperReturnReview, PaperScan) {
        let (service, tasks) = try workspace()
        let proof = try service.proof(day: base, stock: .a4, tasks: tasks, now: base)
        let review = try service.keep(proof)
        return try (service, tasks, review, scan(proof.page))
    }

    private func scan(_ page: PaperChecklist) throws -> PaperScan {
        let corners = [CGPoint(x: 69, y: 79), CGPoint(x: 831, y: 79),
                       CGPoint(x: 831, y: 1111), CGPoint(x: 69, y: 1111)]
        return try PaperFixtureImage(page.layout).scan().read(corners: corners)
    }

    func testDistinctBriefingCandidatesAndApprovalBounds() throws {
        let (service, tasks) = try workspace()
        let first = tasks[0]
        var brief = BriefPlan(day: base)
        brief.taskIDs = [first.id, tasks[1].id, first.id]
        let policy = PaperReturnPolicy(disabled: [], exclusions: [])
        let day = policy.candidates(tasks: tasks, projects: [], briefs: [brief], day: base)
        XCTAssertEqual(day.map(\.id), [first.id, tasks[1].id])
        let all = policy.candidates(tasks: tasks, projects: [], briefs: [brief], day: base, all: true)
        XCTAssertEqual(all.count, 3)
        let noBrief = PaperReturnPolicy(disabled: ["briefing"], exclusions: [])
        XCTAssertEqual(noBrief.candidates(tasks: tasks, projects: [], briefs: [brief], day: base).map(\.id), [first.id])
        XCTAssertThrowsError(try service.proof(day: base, stock: .a4, tasks: []))
        XCTAssertThrowsError(try service.proof(day: base, stock: .a4, tasks: tasks + [first]))
        XCTAssertThrowsError(try service.proof(day: base, stock: .a4, tasks: (0..<13).map { WorkItem(title: String($0)) }))
        let proof = try service.proof(day: base, stock: .letter, tasks: tasks)
        XCTAssertTrue(try service.database.all(PaperChecklist.self).isEmpty)
        try service.keep(proof)
        try service.recheck(proof)
        XCTAssertThrowsError(try service.keep(proof))
    }

    func testConsentCompletionPreviewRepeatAndDurableUndo() throws {
        let (service, tasks, review, image) = try prepared()
        let selected: Set<UUID> = [tasks[0].id, tasks[1].id]
        let plan = try service.plan(review, scan: image, selected: selected, completed: instant, now: now)
        XCTAssertEqual(plan.actions.map(\.mark), [.marked, .uncertain])
        XCTAssertEqual(plan.actions.compactMap(\.next).count, 1)
        XCTAssertEqual(plan.actions[0].next?.day, Planner().addingDays(1, to: instant))
        XCTAssertThrowsError(try service.apply(plan, now: now))
        XCTAssertEqual(try service.database.all(WorkItem.self).count, 3)
        let batch = try service.apply(plan, approved: true, now: now)
        XCTAssertEqual(batch.changes.count, 2)
        XCTAssertEqual(batch.repeats, 1)
        let next = try XCTUnwrap(service.database.get(WorkItem.self, id: tasks[0].id)?.nextID)
        XCTAssertEqual(try service.database.get(WorkItem.self, id: next)?.day, plan.actions[0].next?.day)
        XCTAssertEqual(try service.database.get(WorkItem.self, id: tasks[1].id)?.completedAt, instant)
        XCTAssertThrowsError(try service.apply(plan, approved: true, now: now))
        let reopened = PaperReturnService(database: try Database(url: service.database.url))
        let live = try reopened.review(review.page.id)
        XCTAssertNil(live.printable)
        XCTAssertEqual(live.rows.map(\.status), [.confirmed, .confirmed, .ready])
        XCTAssertThrowsError(try reopened.plan(live, scan: image, selected: selected, completed: instant, now: now))
        let body = String(decoding: try Database.encoder().encode(live.page), as: UTF8.self)
        for secret in ["PRIVATE", "pixels", "path", "인쇄물"] { XCTAssertFalse(body.contains(secret)) }
        try reopened.undo(batch, on: live)
        XCTAssertEqual(try reopened.database.get(WorkItem.self, id: tasks[0].id), tasks[0])
        XCTAssertEqual(try reopened.database.get(WorkItem.self, id: tasks[1].id), tasks[1])
        XCTAssertNil(try reopened.database.get(WorkItem.self, id: next))
        let undone = try reopened.review(live.page.id)
        XCTAssertTrue(undone.page.confirmed.isEmpty)
        XCTAssertNotNil(undone.printable)
        XCTAssertNotNil(undone.page.batches.first?.undone)
        XCTAssertThrowsError(try reopened.undo(batch, on: undone))
    }

    func testWrongCodeBlankRowsAndImplausibleInstantCannotApply() throws {
        let (service, tasks, review, image) = try prepared()
        let other = try service.proof(day: base, stock: .a4, tasks: tasks, now: base)
        XCTAssertThrowsError(try review.validate(scan(other.page)))
        for invalid: Set<UUID> in [[], [UUID()], [tasks[2].id], [tasks[0].id, tasks[2].id]] {
            XCTAssertThrowsError(try service.plan(review, scan: image, selected: invalid, completed: instant, now: now))
        }
        for invalid in [base.addingTimeInterval(-3600), now.addingTimeInterval(1)] {
            XCTAssertThrowsError(try service.plan(review, scan: image, selected: [tasks[0].id], completed: invalid, now: now))
        }
        XCTAssertTrue(try service.database.all(WorkItem.self).allSatisfy { !$0.isDone })
    }

    func testSeparateTimesDoNotRepeatPriorCompletions() throws {
        let (service, tasks, original, image) = try prepared()
        let first = try service.plan(original, scan: image, selected: [tasks[0].id], completed: instant, now: now)
        try service.apply(first, approved: true, now: now)
        let later = try service.review(original.page.id)
        let second = try service.plan(later, scan: image, selected: [tasks[1].id], completed: now, now: now)
        try service.apply(second, approved: true, now: now)
        let final = try service.review(original.page.id)
        XCTAssertEqual(final.page.batches.map(\.completed), [instant, now])
        XCTAssertEqual(final.page.confirmed.count, 2)
        XCTAssertEqual(try service.database.all(WorkItem.self).count, 4)
        try service.setClosed(true, on: final)
        let closed = try service.review(original.page.id)
        XCTAssertFalse(closed.page.waiting)
        XCTAssertThrowsError(try closed.validate(image))
        try service.setClosed(false, on: closed)
        let reopened = try service.review(original.page.id)
        try service.remove(reopened)
        XCTAssertThrowsError(try service.review(original.page.id))
        XCTAssertEqual(try service.database.all(WorkItem.self).filter(\.isDone).count, 2)
    }

    func testConcurrentTaskEditRevertAndDelete() throws {
        let (service, tasks, review, image) = try prepared()
        let plan = try service.plan(review, scan: image, selected: [tasks[0].id, tasks[1].id], completed: instant, now: now)
        let second = try Database(url: service.database.url)
        var changed = tasks[1]
        changed.notes = "revised"
        try second.storeTask(changed)
        try second.storeTask(tasks[1])
        try second.delete(WorkItem.self, id: tasks[2].id)
        XCTAssertThrowsError(try service.apply(plan, approved: true, now: now))
        let result = try service.review(review.page.id)
        XCTAssertEqual(result.rows.map(\.status), [.ready, .changed, .unavailable])
        XCTAssertNil(result.printable)
        XCTAssertTrue(try second.all(WorkItem.self).allSatisfy { !$0.isDone })
        let onlyFirst = try service.plan(result, scan: image, selected: [tasks[0].id], completed: instant, now: now)
        try service.apply(onlyFirst, approved: true, now: now)
        XCTAssertEqual(try second.all(WorkItem.self).filter(\.isDone).map(\.id), [tasks[0].id])
    }

    func testConcurrentClosedAndReopenedPageInvalidatesApproval() throws {
        let (service, tasks, review, image) = try prepared()
        let plan = try service.plan(review, scan: image, selected: [tasks[0].id], completed: instant, now: now)
        let second = PaperReturnService(database: try Database(url: service.database.url))
        try second.setClosed(true, on: review)
        try second.setClosed(false, on: second.review(review.page.id))
        XCTAssertThrowsError(try service.apply(plan, approved: true, now: now))
        XCTAssertThrowsError(try service.remove(review))
    }

    func testSuccessorEditsAndLaterLinksPreventPartialUndo() throws {
        for mode in 0..<4 {
            let (service, tasks, review, image) = try prepared()
            let plan = try service.plan(review, scan: image, selected: [tasks[0].id, tasks[1].id], completed: instant, now: now)
            let batch = try service.apply(plan, approved: true, now: now)
            let second = try Database(url: service.database.url)
            let id = try XCTUnwrap(second.get(WorkItem.self, id: tasks[0].id)?.nextID)
            var next = try XCTUnwrap(second.get(WorkItem.self, id: id))
            switch mode {
            case 0:
                next.title = "New work"
                try second.storeTask(next)
            case 1:
                try second.storeTask(next)
            case 2:
                let proof = try service.proof(day: now, stock: .letter, tasks: [next], now: now)
                try service.keep(proof)
            default:
                var note = Note(title: "New link")
                note.taskID = id
                try second.save(note)
            }
            let latest = try service.review(review.page.id)
            XCTAssertThrowsError(try service.undo(batch, on: latest))
            XCTAssertEqual(try second.all(WorkItem.self).filter(\.isDone).count, 2)
            XCTAssertEqual(try second.get(WorkItem.self, id: id), next)
        }
    }

    func testPrivateAndExcludedRowsCannotBeTransferred() throws {
        let (service, tasks, review, image) = try prepared()
        let plan = try service.plan(review, scan: image, selected: [tasks[0].id], completed: instant, now: now)
        let policy = MemoryPolicy().excluding(.init(tasks[0]))
        try service.database.save(policy)
        XCTAssertThrowsError(try service.apply(plan, approved: true, now: now))
        let current = try service.review(review.page.id)
        XCTAssertNil(current.rows[0].task)
        XCTAssertNil(current.printable)
        XCTAssertThrowsError(try service.proof(day: base, stock: .a4, tasks: tasks))
        var sensitive = WorkItem(title: "Should stay local")
        sensitive.tags = ["private"]
        try service.database.storeTask(sensitive)
        XCTAssertThrowsError(try service.proof(day: base, stock: .a4, tasks: [sensitive]))
        sensitive.tags = []
        sensitive.title = "password: test-only"
        try service.database.storeTask(sensitive)
        XCTAssertThrowsError(try service.proof(day: base, stock: .a4, tasks: [sensitive]))
    }

    func testAggregatesOffByDefaultAndModuleRevocation() throws {
        let (service, tasks, review, image) = try prepared()
        let db = service.database
        XCTAssertThrowsError(try service.sharedTotals())
        try service.setSharing(true, replacing: nil)
        XCTAssertEqual(try service.sharedTotals().waitingPages, 1)
        XCTAssertThrowsError(try service.setSharing(true, replacing: nil))
        let plan = try service.plan(review, scan: image, selected: [tasks[0].id], completed: instant, now: now)
        let second = try Database(url: db.url)
        var switches = ChecklistPreferences()
        for disabled in ["paperReturn", "tasks"] {
            switches.disabled = [disabled]
            try second.save(switches)
            XCTAssertThrowsError(try service.apply(plan, approved: true, now: now))
            XCTAssertThrowsError(try service.sharedTotals())
            XCTAssertThrowsError(try service.review(review.page.id))
        }
        switches.disabled = []
        try second.save(switches)
        try service.apply(plan, approved: true, now: now)
        XCTAssertEqual(try service.sharedTotals().confirmedTasks, 1)
        try service.setSharing(false, replacing: db.all(PaperReturnAccess.self).first)
        XCTAssertThrowsError(try service.sharedTotals())
    }

    func testProjectVisibilityRecheckedBeforeExportApplyAndUndo() throws {
        let (service, tasks) = try workspace()
        let db = service.database
        var project = Project(name: "Exhibit")
        try db.save(project)
        var row = tasks[1]
        row.projectID = project.id
        try db.storeTask(row)
        let plain = PaperReturnPolicy(disabled: [], exclusions: [])
        XCTAssertTrue(plain.candidates(tasks: [row], projects: [], briefs: [], day: base, all: true).isEmpty)
        XCTAssertEqual(plain.candidates(tasks: [row], projects: [project], briefs: [], day: base, all: true), [row])
        let proof = try service.proof(day: base, stock: .a4, tasks: [row], now: base)
        let other = try Database(url: db.url)
        project.archived = true
        try other.save(project)
        XCTAssertThrowsError(try service.keep(proof))
        XCTAssertTrue(try db.all(PaperChecklist.self).isEmpty)
        XCTAssertTrue(plain.candidates(tasks: [row], projects: [project], briefs: [], day: base, all: true).isEmpty)
        project.archived = false
        try other.save(project)
        let page = try service.keep(proof)
        let plan = try service.plan(page, scan: scan(proof.page), selected: [row.id], completed: instant, now: now)
        var switches = ChecklistPreferences()
        switches.disabled = ["projects"]
        try other.save(switches)
        XCTAssertThrowsError(try service.apply(plan, approved: true, now: now))
        XCTAssertThrowsError(try service.recheck(proof))
        XCTAssertNil(try service.review(proof.page.id).rows.first?.task)
        switches.disabled = []
        try other.save(switches)
        let batch = try service.apply(plan, approved: true, now: now)
        let latest = try service.review(proof.page.id)
        let policy = MemoryPolicy().excluding(.init(project))
        try other.save(policy)
        XCTAssertThrowsError(try service.undo(batch, on: latest))
        XCTAssertNil(try service.review(proof.page.id).rows.first?.task)
        XCTAssertEqual(try other.get(WorkItem.self, id: row.id)?.completedAt, instant)
    }

    func testDuplicatePrintedTaskAndLaterReopenPreserveHistory() throws {
        let (service, tasks, first, image) = try prepared()
        let db = service.database, original = tasks[1]
        let second = try service.keep(service.proof(day: base, stock: .letter, tasks: [original], now: base))
        let alternate = try scan(second.page)
        let ids = Set([original.id])
        let reviewedFirst = try service.plan(first, scan: image, selected: ids, completed: instant, now: now)
        let reviewedSecond = try service.plan(second, scan: alternate, selected: ids, completed: instant, now: now)
        let batch = try service.apply(reviewedFirst, approved: true, now: now)
        XCTAssertThrowsError(try service.apply(reviewedSecond, approved: true, now: now))
        XCTAssertEqual(try service.review(second.page.id).rows[0].status, .complete)
        let other = try Database(url: db.url)
        let completed = try XCTUnwrap(other.get(WorkItem.self, id: original.id))
        _ = try Triage(database: other).toggle(completed, now: now)
        let kept = try service.review(first.page.id)
        XCTAssertEqual(kept.page.confirmed, ids)
        XCTAssertThrowsError(try service.undo(batch, on: kept))
        let edited = try service.review(second.page.id)
        XCTAssertEqual(edited.rows[0].status, .changed)
        XCTAssertThrowsError(try service.plan(edited, scan: alternate, selected: ids, completed: now, now: now))
        XCTAssertThrowsError(try service.plan(kept, scan: image, selected: ids, completed: now, now: now))
        XCTAssertFalse(try XCTUnwrap(other.get(WorkItem.self, id: original.id)).isDone)
    }

    func testCivilDateAndClockChangeBetweenReviewAndApply() throws {
        let originalZone = NSTimeZone.default
        defer { NSTimeZone.default = originalZone }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let (a, tasks) = try workspace()
        let paperDate = try XCTUnwrap(TaskCapture.date("2027-03-14"))
        let proof = try a.proof(day: paperDate, stock: .a4, tasks: tasks, now: base)
        let review = try a.keep(proof)
        let ids = Set([tasks[0].id])
        let page = try scan(review.page)
        let plan = try a.plan(review, scan: page, selected: ids, completed: instant, now: now)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let b = PaperReturnService(database: a.database)
        XCTAssertThrowsError(try b.apply(plan, approved: true, now: now))
        let reread = try b.review(review.page.id)
        XCTAssertEqual(reread.page.day, TaskCapture.date("2027-03-14"))
        XCTAssertEqual(reread.page.issued, base)
        let revised = try b.plan(reread, scan: page, selected: ids, completed: instant, now: now)
        let batch = try b.apply(revised, approved: true, now: now)
        XCTAssertEqual(batch.completed, instant)
        XCTAssertEqual(try b.database.get(WorkItem.self, id: tasks[0].id)?.completedAt, instant)
        let nextID = try XCTUnwrap(b.database.get(WorkItem.self, id: tasks[0].id)?.nextID)
        XCTAssertEqual(try b.database.get(WorkItem.self, id: nextID)?.day, revised.actions.first?.next?.day)
    }

    func testFullBackupRestoresUndoAfterLocalPageRemoval() throws {
        let (service, tasks, review, image) = try prepared()
        let proposal = try service.plan(review, scan: image, selected: [tasks[0].id, tasks[1].id],
                                        completed: instant, now: now)
        let batch = try service.apply(proposal, approved: true, now: now)
        try service.setSharing(true, replacing: nil)
        let copy = service.database.url.deletingLastPathComponent().appendingPathComponent("copy.sqlite")
        try service.database.backup(to: copy)
        try service.remove(service.review(review.page.id))
        let restored = PaperReturnService(database: try Database(url: copy))
        let current = try restored.review(review.page.id)
        XCTAssertEqual(try restored.sharedTotals().confirmedTasks, 2)
        XCTAssertEqual(current.page.batches, [batch])
        try restored.undo(batch, on: current)
        XCTAssertEqual(try restored.sharedTotals().confirmedTasks, 0)
        XCTAssertEqual(try restored.database.all(WorkItem.self).count, tasks.count)
        XCTAssertTrue(try restored.database.all(WorkItem.self).allSatisfy { !$0.isDone })
        XCTAssertEqual(try service.database.all(WorkItem.self).filter(\.isDone).count, 2)
        XCTAssertNil(BackupCategory.paperReturn.portable)
    }

    func testReferenceBlocksUndoOfEarlierGeneratedRepeat() throws {
        let (service, tasks) = try workspace()
        let triage = Triage(database: service.database)
        let receipt = try triage.toggle(tasks[0], now: now)
        let next = try XCTUnwrap(receipt.spawned)
        let proof = try service.proof(day: now, stock: .a4, tasks: [next], now: now)
        let page = try service.keep(proof)
        XCTAssertThrowsError(try triage.undo(receipt))
        try service.remove(page)
        try triage.undo(receipt)
        XCTAssertNil(try service.database.get(WorkItem.self, id: next.id))
    }
}
