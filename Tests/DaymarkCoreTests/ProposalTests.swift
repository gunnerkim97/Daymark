import XCTest
@testable import DaymarkCore

final class ProposalTests: XCTestCase {
    private typealias Row = ProposalDraft.Change
    private let day = TaskCapture.date("2027-03-15")!

    private func workspace() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("proposal.sqlite"))
    }

    private func draft(_ rows: [Row], id: UUID = UUID()) -> ProposalDraft {
        ProposalDraft(id: id, title: "Publication handoff", author: "Unverified worker", reason: "Finish the proofs.", changes: rows)
    }
    private var additions: [Row] {
        [.init("studio", .createProject("Studio")),
         .init("edit", .createTask(.init(title: "교정본 확인", day: day, minute: 570, duration: 30, project: "studio"))),
         .init("proof", .createTask(.init(title: "Send the proof", day: day, minute: 580, duration: 25, after: ["edit"])))]
    }

    func testReviewOmitsPrivateFieldsAndSelectionIsClosedOverDependencies() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let item = try service.submit(draft(additions))
        let review = try service.review(item.id)
        XCTAssertEqual(review.readyKeys(), ["studio","edit","proof"])
        XCTAssertEqual(Set(review.issues(for: ["edit", "proof"]).keys), ["edit","proof"])
        XCTAssertEqual(review.warnings(for: review.allKeys)["proof"]?.count, 2)
        XCTAssertTrue(review.warnings(for: ["studio","edit"]).isEmpty)
        for keys: Set<String> in [[], ["studio", "proof"], ["proof"], ["unknown"], ["studio", "edit", "unknown"]] {
            XCTAssertThrowsError(try service.apply(review, selected: keys))
        }
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        let receipt = try service.apply(review, selected: ["studio","edit"])
        XCTAssertTrue(receipt.isPartial)
        XCTAssertEqual(receipt.selected, ["studio","edit"])
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        let task = try XCTUnwrap(try db.all(WorkItem.self).first)
        XCTAssertEqual(task.projectID, try db.all(Project.self).first?.id)
        XCTAssertEqual(task.day, day)
        XCTAssertEqual(task.minute, 570)
        XCTAssertThrowsError(try service.apply(review, selected: ["studio","edit"]))
        let reopened = ProposalService(database: try Database(url: db.url))
        let saved = try reopened.review(item.id)
        XCTAssertEqual(saved.proposal, receipt)
        try reopened.undo(saved)
        XCTAssertThrowsError(try reopened.undo(saved))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        XCTAssertEqual(try service.review(item.id).proposal.state, .undone)
    }

    func testMixedChangesAreReversibleAndPrivateDataIsNotDuplicated() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let oldProject = Project(name: "Existing")
        try db.save(oldProject)
        var item = WorkItem(title: "Existing task")
        item.projectID = oldProject.id
        item.notes = "DO NOT COPY THIS"
        item.tags = ["Original"]
        item.prerequisites = []
        item.steps = [Step(title: "HIDDEN CHECKLIST ITEM")]
        item.day = day
        item.minute = 540
        item.reminder = 5
        try db.storeTask(item)
        let note = Note(title: "Original note", body: "PRIVATE BEGINNING " + String(repeating: "x", count: 500))
        try db.save(note)
        let original = try XCTUnwrap(try db.get(WorkItem.self, id: item.id))
        let oldNote = try XCTUnwrap(try db.get(Note.self, id: note.id))
        let patch = ProposalDraft.TaskDelta(title: "New task name", minute: 650, duration: 20, priority: 3, tags: ["original","print"], project: "studio", after: ["edit"])
        let rows = additions + [
            Row("review", .editTask(item.id, version: try ProposalService.version(original), patch)),
            Row("log", .appendNote(note.id, version: try ProposalService.version(oldNote), text: "Approved paragraph."))]
        let proposal = try service.submit(draft(rows))
        let saved = String(decoding: try Database.encoder().encode(proposal), as: UTF8.self)
        for secret in ["DO NOT COPY THIS", "HIDDEN CHECKLIST ITEM", "PRIVATE BEGINNING"] {
            XCTAssertFalse(saved.contains(secret))
        }
        let review = try service.review(proposal.id)
        XCTAssertTrue(review.warnings(for: review.allKeys)["review"]?.contains(where: { $0.contains("reminder") }) == true)
        try service.apply(review, selected: review.allKeys)
        let changed = try XCTUnwrap(try db.get(WorkItem.self, id: item.id))
        XCTAssertEqual(changed.tags, ["Original","print"])
        XCTAssertEqual(changed.title, "New task name")
        XCTAssertEqual(changed.projectID, proposal.rows[0].recordID)
        XCTAssertEqual(changed.waitsFor, [proposal.rows[1].recordID])
        XCTAssertEqual(changed.notes, original.notes)
        XCTAssertEqual(changed.steps, original.steps)
        XCTAssertEqual(try db.get(Note.self, id: note.id)?.body, note.body + "\n\nApproved paragraph.")
        try service.undo(service.review(proposal.id))
        XCTAssertEqual(try db.all(WorkItem.self), [original])
        XCTAssertEqual(try db.get(Note.self, id: note.id), oldNote)
        XCTAssertEqual(try db.all(Project.self).map(\.id), [oldProject.id])
    }

    func testEditAndRevertOnSecondConnectionRejectsEntireProposal() throws {
        let db = try workspace(), second = try Database(url: db.url)
        let task = WorkItem(title: "Old")
        try db.storeTask(task)
        let service = ProposalService(database: db)
        let row = Row("update", .editTask(task.id, version: try ProposalService.version(task), .init(title: "Replacement")))
        let proposal = try service.submit(draft(additions + [row]))
        let review = try service.review(proposal.id)
        var newer = task
        newer.title = "Elsewhere"
        try second.storeTask(newer)
        try second.storeTask(task)
        XCTAssertThrowsError(try service.apply(review, selected: review.allKeys))
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        let refreshed = try service.review(proposal.id)
        XCTAssertNotNil(refreshed.conflicts["update"])
        XCTAssertEqual(refreshed.readyKeys(), ["studio","edit","proof"])
        try service.apply(refreshed, selected: refreshed.readyKeys())
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id)?.title, "Old")
    }

    func testAnyInterveningWritePreventsGroupedUndoAndPreservesNewWork() throws {
        let db = try workspace(), other = try Database(url: db.url)
        let service = ProposalService(database: db)
        let item = try service.submit(draft(additions))
        let review = try service.review(item.id)
        try service.apply(review, selected: review.allKeys)
        let accepted = try service.review(item.id)
        let latest = try XCTUnwrap(try other.all(WorkItem.self).first)
        try other.storeTask(latest)
        XCTAssertThrowsError(try service.undo(accepted))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        XCTAssertEqual(try db.all(Project.self).count, 1)
        XCTAssertEqual(try db.get(ChangeProposal.self, id: item.id)?.state, .applied)
    }

    func testLaterLinksFromUnknownModulesStopUndoBeforeAnyRecordIsRemoved() throws {
        struct Future: Record {
            static let kind = "fixtureFuture"
            var id = UUID()
            let taskID: UUID
        }
        let db = try workspace(), other = try Database(url: db.url)
        let service = ProposalService(database: db)
        let item = try service.submit(draft(additions))
        let review = try service.review(item.id)
        try service.apply(review, selected: review.allKeys)
        let approved = try service.review(item.id)
        let future = Future(taskID: item.rows[1].recordID)
        try other.save(future)
        XCTAssertThrowsError(try service.undo(approved))
        XCTAssertEqual(try other.all(WorkItem.self).count, 2)
        XCTAssertEqual(try other.all(Project.self).count, 1)
        try other.delete(Future.self, id: future.id)
        var note = Note(title: "New discussion")
        note.taskID = item.rows[2].recordID
        try other.save(note)
        XCTAssertThrowsError(try service.undo(approved))
        try other.delete(Note.self, id: note.id)
        try service.undo(approved)
        XCTAssertTrue(try db.all(Project.self).isEmpty)
    }

    func testNewConflictingBlockBetweenInspectionAndApplyRequiresAReview() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let proposal = try service.submit(draft(additions))
        let review = try service.review(proposal.id)
        var sudden = WorkItem(title: "Independent request")
        sudden.day = day
        sudden.minute = 590
        try db.storeTask(sudden)
        XCTAssertThrowsError(try service.apply(review, selected: review.allKeys))
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        let next = try service.review(proposal.id)
        XCTAssertEqual(next.warnings(for: ["studio","edit"])["edit"], ["Overlaps another Daymark task."])
        try service.apply(next, selected: next.allKeys)
        XCTAssertEqual(try db.all(WorkItem.self).count, 3)
    }

    func testRequestReplayDoesNotReopenDecisionsOrCreateWork() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let request = draft(additions)
        _ = try service.preview(request)
        XCTAssertTrue(try db.all(ChangeProposal.self).isEmpty)
        let first = try service.submit(request)
        XCTAssertEqual(try service.submit(request), first)
        let review = try service.review(first.id)
        XCTAssertThrowsError(try service.remove(review))
        try service.decline(review)
        XCTAssertThrowsError(try service.apply(review, selected: review.allKeys))
        XCTAssertEqual(try service.submit(request).state, .declined)
        XCTAssertThrowsError(try service.submit(draft([additions[0]], id: request.id)))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        try service.remove(service.review(first.id))
        XCTAssertTrue(try db.all(ChangeProposal.self).isEmpty)
    }

    func testExistingLinksAndIndirectCyclesCannotPartiallyCommit() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let a = WorkItem(title: "A")
        var b = WorkItem(title: "B")
        var c = WorkItem(title: "C")
        try db.storeTask(a)
        try db.storeTask(c)
        b.waitsFor = [c.id]
        try db.storeTask(b)
        let addition = Row("link", .editTask(a.id, version: try ProposalService.version(a), .init(after: [b.id.uuidString])))
        let proposal = try service.submit(draft([additions[0], addition]))
        let review = try service.review(proposal.id)
        c.waitsFor = [a.id]
        try db.storeTask(c)
        XCTAssertThrowsError(try service.apply(review, selected: review.allKeys))
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        XCTAssertTrue(try db.get(WorkItem.self, id: a.id)?.waitsFor.isEmpty == true)
        XCTAssertEqual(try service.review(proposal.id).proposal.state, .pending)
        b.title = "Changed"
        try db.storeTask(b)
        XCTAssertNotNil(try service.review(proposal.id).conflicts["link"])
    }

    func testFullBackupRecoversGroupedUndoAndPortableArchiveOmitsUnapprovedText() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let item = try service.submit(draft(additions))
        try service.apply(service.review(item.id), selected: ["studio", "edit"])
        let portable = String(decoding: try ArchiveIO.export(.json, from: db), as: UTF8.self)
        XCTAssertTrue(portable.contains("Studio"))
        for text in [item.title, item.author, item.reason, "Send the proof", item.id.uuidString] {
            XCTAssertFalse(portable.contains(text))
        }
        let path = db.url.deletingLastPathComponent().appendingPathComponent("Snapshot.sqlite")
        try db.backup(to: path)
        let inventory = try BackupInventory.scan(path, copy: true)
        XCTAssertEqual(inventory.entries[.proposals]?.count, 1)
        XCTAssertNil(BackupCategory.proposals.portable)
        let copy = try Database(url: path)
        let restored = ProposalService(database: copy)
        let saved = try restored.review(item.id)
        XCTAssertEqual(saved.proposal.state, .applied)
        try restored.undo(saved)
        XCTAssertTrue(try copy.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try copy.all(Project.self).isEmpty)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testUndoParagraphRespectsOriginalLineEndingsAndCombiningCharacters() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let bodies = ["", "Original\r", "Original\n", "Original\r\n", "서울 e\u{301} 👩‍💻"]
        for body in bodies {
            let note = Note(title: "Old notebook", body: body)
            try db.save(note)
            let original = try XCTUnwrap(try db.get(Note.self, id: note.id))
            let proposal = try service.submit(draft([
                Row("note", .appendNote(note.id, version: try ProposalService.version(original), text: "A second paragraph."))]))
            try service.apply(service.review(proposal.id), selected: ["note"])
            try service.undo(service.review(proposal.id))
            let result = try XCTUnwrap(try db.get(Note.self, id: note.id))
            XCTAssertEqual(Data(result.body.utf8), Data(body.utf8))
            XCTAssertEqual(result, original)
        }
    }

    func testDayImpactRecalculatesSelectedEffortAndRequiresCurrentTotals() throws {
        let db = try workspace()
        let service = ProposalService(database: db)
        let previous = TaskCapture.date("2027-03-14")!
        var existing = WorkItem(title: "Account for a move")
        existing.day = previous
        existing.duration = 40
        try db.storeTask(existing)
        var done = WorkItem(title: "Already complete")
        done.day = day
        done.completedAt = Date()
        try db.storeTask(done)
        let old = try XCTUnwrap(try db.get(WorkItem.self, id: existing.id))
        let packet = draft([
            Row("move", .editTask(old.id, version: try ProposalService.version(old), .init(day: day, duration: 25))),
            Row("new", .createTask(.init(title: "One more task", day: day, duration: 15)))])
        let submitted = try service.submit(packet)
        let review = try service.review(submitted.id)
        let full = review.impact(for: review.allKeys)
        XCTAssertEqual(full.map(\.id), [previous, day])
        XCTAssertEqual(full.map(\.before), [40, 0])
        XCTAssertEqual(full.map(\.after), [0, 40])
        XCTAssertEqual(full.map(\.keys), [["move"], ["move", "new"]])
        XCTAssertEqual(review.impact(for: ["new"]).map(\.minutesAdded), [15])
        XCTAssertTrue(review.impact(for: []).isEmpty)
        var later = WorkItem(title: "Later commitment")
        later.day = previous
        try db.storeTask(later)
        XCTAssertThrowsError(try service.apply(review, selected: review.allKeys))
        XCTAssertEqual(try db.get(WorkItem.self, id: old.id), old)
        try service.apply(review, selected: ["new"])
        XCTAssertEqual(try db.all(WorkItem.self).count, 4)
    }

    func testLocalPromptSharesOnlyExplicitLabelsAndSchedulingFields() throws {
        var item = WorkItem(title: "Chosen task")
        item.notes = "Hidden task memo"
        item.steps = [Step(title: "Hidden checklist item")]
        item.tags = ["Private label"]
        item.day = day
        item.minute = 630
        item.duration = 45
        let note = Note(title: "Recipient", body: "Private text")
        let project = Project(name: "Studio")
        let request = try ProposalPrompt(goal: "Prepare the proof", tasks: [item], projects: [project],
                                         notes: [note], includeTasks: true, includeProjects: true, day: day)
        let taskVersion = try ProposalService.version(item)
        let noteVersion = try ProposalService.version(note)
        for text in [item.title, note.title, project.name, "10:30", "2027-03-15", request.id.uuidString,
                     taskVersion, noteVersion, "editTask", "appendNote", "createProject"] {
            XCTAssertTrue(request.text.contains(text))
        }
        for text in [note.body, item.notes, item.steps[0].title, item.tags[0]] {
            XCTAssertFalse(request.text.contains(text))
        }
        let basic = try ProposalPrompt(goal: "Plan a walk", tasks: [], projects: [], notes: [],
                                       includeTasks: true, includeProjects: false, day: day)
        XCTAssertFalse(basic.text.contains("createProject"))
        XCTAssertFalse(basic.text.contains("editTask"))
        XCTAssertFalse(basic.text.contains("appendNote"))
        XCTAssertTrue(basic.text.contains("createTask"))
        XCTAssertThrowsError(try ProposalPrompt(goal: "Invalid", tasks: [item], projects: [], notes: [],
                                                includeTasks: false, includeProjects: true, day: day))
        XCTAssertThrowsError(try ProposalPrompt(goal: "Over limit", tasks: Array(repeating: item, count: 13), projects: [],
                                                notes: [], includeTasks: true, includeProjects: true, day: day))
    }

    func testExamplePacketPreviewsAndDatesRoundTripAcrossSpringDST() throws {
        let json = ProposalPacket.example(day: day)
        let request = try ProposalPacket.decode(Data(json.utf8))
        let db = try workspace()
        let value = try ProposalService(database: db).submit(request)
        let stored = try XCTUnwrap(try db.get(ChangeProposal.self, id: value.id))
        XCTAssertEqual(stored.rows[0].after?.day, day)
        XCTAssertEqual(stored.rows[1].requires, ["select"])
        XCTAssertThrowsError(try ProposalPacket.decode(Data((json + "trailing text").utf8)))
        XCTAssertThrowsError(try ProposalPacket.decode(Data(repeating: 32, count: ProposalPacket.byteLimit + 1)))
    }
}
