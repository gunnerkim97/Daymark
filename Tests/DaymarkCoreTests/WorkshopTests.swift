import XCTest
@testable import DaymarkCore

final class WorkshopTests: XCTestCase {
    private struct Access: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: Set<String> = []
    }

    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Workshop.sqlite"))
    }

    private func recipe() -> WorkshopRecipe { WorkshopRecipe(name: "Weekly actions") }

    private func meeting(_ db: Database) throws -> Note {
        var draft = MeetingDraft()
        draft.title = "출시 준비 회의"
        draft.tags = ["Print", "Urgent"]
        draft.meeting.discussion = "- [ ] Discussion should stay here"
        draft.meeting.actions = [
            MeetingAction(title: "Confirm new ink", owner: "유진", deadline: try XCTUnwrap(TaskCapture.date("2027-03-14"))),
            MeetingAction(title: "Invite editors")
        ]
        return try MeetingService(database: db).save(draft)
    }

    private func approve(_ service: WorkshopService, _ plan: WorkshopPlan,
                         _ changes: WorkshopChanges = .init()) throws -> WorkshopRun {
        try service.apply(plan, changes: changes, approving: Set(plan.review(changes).selected.map(\.id)))
    }

    func testExtractorsRespectFencesMarkersAndCivilDeadlines() throws {
        let db = try store()
        let service = WorkshopService(database: db)
        try db.save(Note(title: "출시", body: """
            - [ ] Send proof
            + [x] Old
            [X] Already done
            ~~not a fence~~
            1. Prepare binding
            - TODO: Book press
            * 할 일: 검토 요청
            > TODO: Quote
            <!--
            TODO: Hidden
            -->
            ~~~swift
            - [ ] Example
            ~~~~
            ☐ Print covers
            """))
        let note = try meeting(db)
        var filter = recipe()
        var plan = try service.preview(filter)
        XCTAssertEqual(plan.proposals.map(\.original.title),
                       ["Confirm new ink", "Invite editors", "Send proof", "Book press", "Print covers"])
        XCTAssertEqual(plan.proposals.first?.original.deadline, TaskCapture.date("2027-03-14"))
        XCTAssertEqual(plan.proposals[1].source.id, note.id)
        XCTAssertEqual(plan.proposals.last?.number, 15)
        filter.extraction = .checkboxes
        plan = try service.preview(filter)
        XCTAssertEqual(plan.proposals.map(\.original.title), ["Send proof", "Print covers"])
        filter.extraction = .list
        XCTAssertEqual(try service.preview(filter).proposals.map(\.original.title),
                       ["Send proof", "Prepare binding", "TODO: Book press", "할 일: 검토 요청", "Print covers"])
        filter.extraction = .marked
        filter.marker = "할 일:"
        XCTAssertEqual(try service.preview(filter).proposals.map(\.original.title), ["검토 요청"])
        filter.extraction = .meeting
        XCTAssertEqual(try service.preview(filter).proposals.map(\.original.title), ["Confirm new ink", "Invite editors"])
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try db.all(WorkshopRun.self).isEmpty)
    }

    func testRoutingProjectScopeManualSelectionAndUnmatched() throws {
        let db = try store()
        let project = Project(name: "Packaging")
        try db.save(project)
        var task = WorkItem(title: "Context")
        task.projectID = project.id
        try db.storeTask(task)
        var linked = Note(title: "Press", body: "[ ] Order paper")
        linked.taskID = task.id
        linked.tags = ["Press", "Fast"]
        try db.save(linked)
        try db.save(Note(title: "Elsewhere", body: "TODO: Call supplier"))
        let service = WorkshopService(database: db)
        var filter = recipe()
        filter.sourceProjectID = project.id
        filter.tag = "#ＰＲＥＳＳ"
        filter.branches = [.init(tag: "fast", destination: .init(projectID: project.id, minutes: 10, priority: 2)),
                           .init(tag: "press", destination: .init(minutes: 20))]
        let plan = try service.preview(filter)
        XCTAssertEqual(plan.inputs.map(\.id), [linked.id])
        XCTAssertEqual(plan.proposals.first?.original.destination, filter.branches[0].destination)
        filter.branches.swapAt(0, 1)
        XCTAssertEqual(try service.preview(filter).proposals.first?.original.destination.minutes, 20)
        filter.sourceProjectID = nil
        filter.tag = ""
        filter.includeUnmatched = false
        XCTAssertEqual(try service.preview(filter).review().rows.map(\.state), [.unmatched, .selected])
        filter.automatic = false
        filter.noteIDs = [linked.id, UUID()]
        try service.save(filter)
        XCTAssertEqual(try service.preview(filter).inputs.map(\.id), [linked.id])
        try db.delete(Note.self, id: linked.id)
        XCTAssertTrue(try service.preview(filter).inputs.isEmpty)
        XCTAssertTrue(try service.catalog(pinning: filter.noteIDs).sources.allSatisfy { $0.id != linked.id })
    }

    func testEditableReviewMeetingLinksAndDurableUndo() throws {
        let db = try store()
        let note = try meeting(db)
        let service = WorkshopService(database: db)
        var filter = recipe()
        filter.copyTags = true
        try service.save(filter)
        let plan = try service.preview(filter)
        var changes = WorkshopChanges()
        let first = plan.proposals[0]
        var edit = first.original
        edit.title = "Confirm the purple ink"
        edit.destination = .init(minutes: 15, priority: 3)
        changes.edits[first.id] = edit
        changes.excluded.insert(plan.proposals[1].id)
        XCTAssertEqual(plan.review(changes).minutes, 15)
        XCTAssertThrowsError(try service.apply(plan, changes: changes, approving: Set(plan.proposals.map(\.id))))
        let run = try approve(service, plan, changes)
        XCTAssertEqual(run.recipeID, filter.id)
        XCTAssertEqual(run.entries.count, 1)
        let added = try XCTUnwrap(db.all(WorkItem.self).first)
        XCTAssertEqual(added.title, edit.title)
        XCTAssertEqual(added.priority, 3)
        XCTAssertEqual(added.duration, 15)
        XCTAssertNil(added.day)
        XCTAssertEqual(added.tags, note.tags)
        XCTAssertTrue(added.notes.contains("유진"))
        XCTAssertEqual(added.deadline, TaskCapture.date("2027-03-14"))
        let changed = try XCTUnwrap(db.get(Note.self, id: note.id))
        XCTAssertEqual(changed.displayMeeting?.actions.first?.taskID, added.id)
        XCTAssertTrue(changed.body.contains(added.id.uuidString) || changed.body.contains(added.id.uuidString.lowercased()))
        XCTAssertEqual(try service.preview(filter).proposals.map(\.original.title), ["Invite editors"])
        XCTAssertThrowsError(try approve(service, plan))
        let reopened = try Database(url: db.url)
        let receipt = try XCTUnwrap(reopened.all(WorkshopRun.self).first)
        try WorkshopService(database: reopened).undo(receipt)
        XCTAssertEqual(try db.get(Note.self, id: note.id)?.body, note.body)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertEqual(try service.preview(filter).proposals.count, 2)
        XCTAssertThrowsError(try service.undo(receipt))
    }

    func testFingerprintsSurviveRenamesMovementTaskRemovalAndRecipeDeletion() throws {
        let db = try store()
        var note = Note(title: "Very private source", body: "TODO: Contact studio\n- [ ] contact  Studio")
        try db.save(note)
        let service = WorkshopService(database: db)
        let filter = recipe()
        try service.save(filter)
        let plan = try service.preview(filter)
        XCTAssertEqual(plan.review().rows.map(\.state), [.selected, .repeated])
        var changes = WorkshopChanges()
        var edit = plan.proposals[0].original
        edit.title = "Call 민아"
        changes.edits[plan.proposals[0].id] = edit
        let run = try approve(service, plan, changes)
        try db.delete(WorkItem.self, id: run.entries[0].taskID)
        try service.delete(filter)
        note.body = "\n\n- [ ] CONTACT Studio"
        try db.save(note)
        XCTAssertEqual(try service.preview(recipe()).review().rows.map(\.state), [.previous])
        let stored = String(decoding: try JSONEncoder().encode(run), as: UTF8.self)
        for text in [note.title, "studio", "민아", filter.name] {
            XCTAssertFalse(stored.localizedCaseInsensitiveContains(text))
        }
        XCTAssertThrowsError(try service.undo(run))
        try service.forget(run)
        XCTAssertEqual(try service.preview(recipe()).review().selected.count, 1)
    }

    func testConflictsAndExceptionsUseFinalEditedTitles() throws {
        let db = try store()
        try db.save(Note(title: "First", body: "TODO: proof"))
        try db.save(Note(title: "Second", body: "TODO: PROOF\n- [ ] send report"))
        try db.storeTask(WorkItem(title: "Send   REPORT"))
        let service = WorkshopService(database: db)
        let plan = try service.preview(recipe())
        XCTAssertEqual(plan.review().rows.map(\.state), [.selected, .existing, .duplicate])
        var changes = WorkshopChanges()
        var output = plan.proposals[1].original
        output.title = "Send the March report"
        changes.edits[plan.proposals[1].id] = output
        changes.excluded.insert(plan.proposals[0].id)
        XCTAssertEqual(plan.review(changes).rows.map(\.state), [.excluded, .selected, .selected])
        output.destination.minutes = -50
        changes.edits[plan.proposals[1].id] = output
        XCTAssertThrowsError(try approve(service, plan, changes))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testRejectStaleSourcesRecipesDestinationsAndOtherClients() throws {
        let db = try store()
        let db2 = try Database(url: db.url)
        let service = WorkshopService(database: db)
        let note = Note(title: "Brief", body: "TODO: Check ink")
        try db.save(note)
        var project = Project(name: "Local")
        try db.save(project)
        var filter = recipe()
        filter.fallback.projectID = project.id
        try service.save(filter)
        var plan = try service.preview(filter)
        try db2.save(note) // same data, fresh sequence
        XCTAssertThrowsError(try approve(service, plan))
        plan = try service.preview(filter)
        try db2.storeTask(WorkItem(title: "Check ink"))
        XCTAssertThrowsError(try approve(service, plan))
        plan = try service.preview(filter)
        var updated = filter
        updated.name = "Updated"
        try WorkshopService(database: db2).save(updated, replacing: filter)
        XCTAssertThrowsError(try service.delete(filter))
        XCTAssertThrowsError(try service.save(filter, replacing: filter))
        XCTAssertThrowsError(try service.preview(filter, replacing: filter))
        let draft = try service.preview(updated)
        project.archived = true
        try db2.save(project)
        XCTAssertThrowsError(try service.preview(updated))
        XCTAssertFalse(draft.proposals.isEmpty)
        XCTAssertTrue(try db.all(WorkshopRun.self).isEmpty)
    }

    func testUndoNeverRemovesEditedTasksMeetingsOrNewReferences() throws {
        let db = try store()
        let service = WorkshopService(database: db)
        let note = try meeting(db)
        let receipt = try approve(service, service.preview(recipe()))
        var reference = Note(title: "New work")
        reference.taskID = receipt.entries[0].taskID
        try db.save(reference)
        XCTAssertThrowsError(try service.undo(receipt))
        try db.delete(Note.self, id: reference.id)
        let updated = try XCTUnwrap(db.get(Note.self, id: note.id))
        try db.save(updated)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        XCTAssertEqual(try db.get(Note.self, id: note.id)?.relatedTaskIDs.count, 2)
        try db.save(Note(title: "More", body: "[ ] Slot B\n[ ] Slot C"))
        let second = try approve(service, service.preview(recipe()))
        let edited = try XCTUnwrap(db.get(WorkItem.self, id: second.entries[1].taskID))
        try db.storeTask(edited)
        XCTAssertThrowsError(try service.undo(second))
        XCTAssertEqual(try db.all(WorkItem.self).count, 4)
    }

    func testUnavailableModulesAndRestrictedOrigins() throws {
        let db = try store()
        let service = WorkshopService(database: db)
        for origin in ["Meeting", "Decision", "Research", "Routine", "Table Lab", "Listening room", "Unknown", "From Agent"] {
            var privateNote = Note(title: "Unauthorized", body: "[ ] Private")
            privateNote.origin = origin
            try db.save(privateNote)
        }
        var reading = Note(title: "From pack", body: "[ ] Article")
        reading.readingItemID = UUID()
        try db.save(reading)
        try db.save(Note(title: "Eligible", body: "[ ] Allowed"))
        var filter = recipe()
        let project = Project(name: "Never show")
        try db.save(project)
        filter.fallback.projectID = project.id
        let plan = try service.preview(filter)
        XCTAssertEqual(plan.inputs.map(\.title), ["Eligible"])
        var access = Access()
        for blocked in ["workshop", "tasks", "library"] {
            access.disabled = [blocked]
            try db.save(access)
            XCTAssertThrowsError(try service.catalog())
            XCTAssertThrowsError(try service.summary())
            XCTAssertThrowsError(try service.save(filter))
            XCTAssertThrowsError(try service.preview(filter))
            XCTAssertThrowsError(try approve(service, plan))
        }
        access.disabled = ["projects"]
        try db.save(access)
        XCTAssertThrowsError(try service.preview(filter))
        XCTAssertTrue(try service.catalog().projects.isEmpty)
        XCTAssertEqual(try service.preview(recipe()).review().selected.count, 1)
        XCTAssertThrowsError(try approve(service, plan))
    }


    func testApprovalsAreBoundedAndLaterRunsOnlyOfferRemainingTasks() throws {
        let db = try store()
        let service = WorkshopService(database: db)
        let filter = recipe()
        let note = Note(title: "Batch", body: (1...102).map { "[ ] Envelope \($0)" }.joined(separator: "\n"))
        try db.save(note)
        let plan = try service.preview(filter)
        XCTAssertThrowsError(try approve(service, plan))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        var changes = WorkshopChanges()
        changes.excluded = Set(plan.proposals.suffix(2).map(\.id))
        let run = try approve(service, plan, changes)
        XCTAssertEqual(run.entries.count, 100)
        XCTAssertEqual(try service.preview(filter).review().selected.map(\.output.title), ["Envelope 101", "Envelope 102"])
        XCTAssertThrowsError(try approve(service, plan, changes))
        try service.undo(run)
        XCTAssertEqual(try service.preview(filter).review().selected.count, 102)
    }

    func testAnotherClientChangingContentWithoutReplacingTheRowIsDetected() throws {
        let db = try store()
        let service = WorkshopService(database: db)
        var source = Note(title: "Press", body: "- [ ] Print")
        try db.save(source)
        let plan = try service.preview(recipe())
        source.body += "\nPrivate edit"
        let second = try Database(url: db.url)
        let json = String(decoding: try Database.encoder().encode(source), as: UTF8.self)
        try second.memoryQuery("UPDATE records SET json=? WHERE kind=? AND id=?", [json, Note.kind, source.id.uuidString])
        XCTAssertThrowsError(try approve(service, plan))
        XCTAssertEqual(try db.get(Note.self, id: source.id)?.body, source.body)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }

    func testFullBackupCanReopenAndUndoWithoutKeepingAnySourceTextInReceipts() throws {
        let db = try store()
        var filter = recipe()
        let service = WorkshopService(database: db)
        let note = try meeting(db)
        filter.automatic = false
        filter.noteIDs = [note.id]
        try service.save(filter)
        let run = try approve(service, service.preview(filter))
        XCTAssertEqual(BackupCategory(kind: WorkshopRecipe.kind), .workshop)
        XCTAssertEqual(BackupCategory(kind: WorkshopRun.kind), .workshop)
        XCTAssertNil(BackupCategory.workshop.portable)
        let path = db.url.deletingLastPathComponent().appendingPathComponent("Full.sqlite")
        try db.backup(to: path)
        let restored = try Database(url: path)
        let recovered = WorkshopService(database: restored)
        XCTAssertEqual(try recovered.summary(), .init(recipes: 1, batches: 1, approvals: 2))
        let receipt = try XCTUnwrap(restored.get(WorkshopRun.self, id: run.id))
        let labels = String(decoding: try Database.encoder().encode(receipt), as: UTF8.self)
            + String(decoding: try Database.encoder().encode(filter), as: UTF8.self)
        for text in [note.title, "Confirm new ink", "유진", "Invite editors"] { XCTAssertFalse(labels.contains(text)) }
        try recovered.undo(receipt)
        XCTAssertEqual(try restored.get(Note.self, id: note.id)?.displayMeeting, note.displayMeeting)
        XCTAssertEqual(try recovered.summary(), .init(recipes: 1, batches: 0, approvals: 0))
        XCTAssertEqual(try service.summary().approvals, 2)
    }

    func testChangingExtractorsCannotApproveTheSameLineTwice() throws {
        for mode in [WorkshopRecipe.Extraction.marked, .list] {
            let db = try store()
            let service = WorkshopService(database: db)
            try db.save(Note(title: "Next", body: "- 할 일: 표지 확인"))
            var source = WorkshopRecipe(name: "Review", extraction: mode)
            source.marker = "할 일:"
            let receipt = try approve(service, service.preview(source))
            try db.delete(WorkItem.self, id: receipt.entries[0].taskID)
            source.extraction = mode == .list ? .marked : .list
            let other = try service.preview(source).review()
            XCTAssertEqual(other.rows.map(\.state), [.previous])
        }
    }

    func testLimitsAndBoundedHistory() throws {
        let db = try store()
        let service = WorkshopService(database: db)
        var filter = recipe()
        filter.branches = [.init(tag: "test"), .init(tag: "#TEST")]
        XCTAssertThrowsError(try service.save(filter))
        filter.branches = []
        filter.marker = "\n"
        XCTAssertThrowsError(try service.preview(filter))
        filter = recipe()
        let note = Note(title: "Big", body: (1...401).map { "[ ] Item \($0)" }.joined(separator: "\n"))
        try db.save(note)
        XCTAssertThrowsError(try service.preview(filter))
        for index in 0...WorkshopCatalog.limit {
            try db.save(Note(title: "\(index)", body: "TODO: Item \(index)"))
        }
        let auto = try service.preview(filter)
        XCTAssertEqual(auto.catalog.sources.count, WorkshopCatalog.limit)
        XCTAssertTrue(auto.catalog.hasMore)
        XCTAssertEqual(auto.inputs.count, WorkshopRecipe.batchLimit)
        filter.automatic = false
        filter.noteIDs = [note.id]
        XCTAssertThrowsError(try service.preview(filter))
        filter.noteIDs = (0...WorkshopRecipe.batchLimit).map { _ in UUID() }
        XCTAssertThrowsError(try service.preview(filter))
    }
}
