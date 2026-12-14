import XCTest
@testable import DaymarkCore

final class MeetingPrepTests: XCTestCase {
    private func store() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("prep.sqlite"))
    }

    func testBudgetHasOneQuestionAndNoImplicitSelection() throws {
        let db = try store()
        let service = MeetingService(database: db)
        let task = WorkItem(title: "Send the proofs")
        let note = Note(title: "Private", body: "No implicit context")
        try db.storeTask(task)
        try db.save(note)
        let empty = try service.prepareAgenda(MeetingPrep(question: "  What next?  "))
        XCTAssertEqual(empty.slots.map(\.kind), [.question, .wrap])
        XCTAssertEqual(empty.slots[0].prompt, "What next?")
        XCTAssertTrue(empty.tasks.isEmpty && empty.notes.isEmpty)
        XCTAssertNil(empty.project)
        for minutes in [10, 11, 15, 25, 37, 60, 179, 180] {
            let input = MeetingPrep(question: "Which cover?", minutes: minutes, taskIDs: [task.id], noteIDs: [note.id])
            let plan = try service.prepareAgenda(input)
            XCTAssertEqual(plan.slots.map(\.kind), [.background, .work, .question, .wrap])
            XCTAssertEqual(plan.slots.map(\.minutes).reduce(0, +), minutes)
            XCTAssertTrue(plan.slots.allSatisfy { $0.minutes > 0 })
            XCTAssertTrue(plan.slots[2].minutes * 2 >= minutes)
            XCTAssertFalse(plan.agenda.contains("Private"))
            XCTAssertFalse(plan.agenda.contains(task.title))
        }
        XCTAssertEqual(try db.all(Note.self).count, 1)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testOnlyExplicitOpenWorkAndCurrentDecisions() throws {
        let db = try store()
        let service = MeetingService(database: db)
        var project = Project(name: "Journal")
        try db.save(project)
        var task = WorkItem(title: "Gather photos")
        try db.storeTask(task)
        var request = MeetingPrep(question: "Use these images?", projectID: project.id, taskIDs: [task.id])
        XCTAssertThrowsError(try service.prepareAgenda(request))
        task.projectID = project.id
        try db.storeTask(task)
        let choices = DecisionService(database: db)
        var choice = DecisionDraft()
        choice.topic = "Cover"
        choice.title = "Use the river photograph"
        choice.rationale = "Private"
        let previous = try choices.apply(choices.preview(choice)).note
        request.noteIDs = [previous.id]
        let plan = try service.prepareAgenda(request)
        XCTAssertTrue(plan.slots[0].prompt.contains("decisions"))
        var draft = try plan.inserting(into: MeetingDraft())
        draft.title = "Planning"
        var next = DecisionDraft(replacing: previous)
        next.title = "Use the ferry"
        next.rationale = "Wider view"
        _ = try choices.apply(choices.preview(next))
        XCTAssertThrowsError(try service.prepareAgenda(request))
        XCTAssertThrowsError(try service.save(draft))
        draft.links.removeAll()
        task.completedAt = Date()
        try db.storeTask(task)
        request.noteIDs = []
        XCTAssertThrowsError(try service.prepareAgenda(request))
        XCTAssertThrowsError(try service.save(draft))
        draft.removeAgendaTask(task.id)
        project.archived = true
        try db.save(project)
        XCTAssertThrowsError(try service.save(draft))
        draft.removeAgendaProject()
        XCTAssertTrue(try service.save(draft).relatedTaskIDs.isEmpty)
    }

    func testSavePreservesTextAndActionsAndCreatesExactBacklinks() throws {
        let db = try store()
        let task = WorkItem(title: "Private task")
        let note = Note(title: "[[Unrelated]]", body: "Private source body")
        let extra = Note(title: "Unrelated")
        try db.storeTask(task)
        try db.save(note)
        try db.save(extra)
        let service = MeetingService(database: db)
        var original = MeetingDraft()
        original.title = "인쇄 검토"
        original.meeting.actions = [MeetingAction(title: "Order the proof")]
        original.meeting.discussion = "Keep this"
        original.meeting.decisions = "Already decided"
        original.links = [note.id]
        let input = MeetingPrep(question: "Which paper?", taskIDs: [task.id], noteIDs: [note.id])
        let proposal = try service.prepareAgenda(input)
        var draft = try proposal.inserting(into: original)
        XCTAssertEqual(draft.links, original.links)
        XCTAssertEqual(draft.meeting.actions, original.meeting.actions)
        XCTAssertEqual(draft.meeting.discussion, original.meeting.discussion)
        XCTAssertEqual(draft.meeting.decisions, original.meeting.decisions)
        XCTAssertThrowsError(try proposal.inserting(into: draft))
        XCTAssertNil(try db.get(Note.self, id: draft.id))
        draft.meeting.agenda += "\nEdited before saving"
        let saved = try service.save(draft)
        XCTAssertEqual(saved.displayMeeting?.agenda, draft.meeting.agenda)
        XCTAssertEqual(saved.relatedTaskIDs, [task.id])
        XCTAssertEqual(saved.links, [note.id])
        XCTAssertFalse(saved.body.contains(task.title))
        XCTAssertFalse(saved.body.contains(note.title))
        XCTAssertFalse(saved.body.contains(note.body))
        let graph = try WorkspaceGraph(.read(from: db))
        XCTAssertEqual(graph.neighbors(of: WorkReference(.note, saved.id)).count, 2)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        let review = try service.preview(MeetingDraft(note: saved))
        XCTAssertEqual(review.rows.count, 1)
        let applied = try service.apply(review, creating: [review.rows[0].id])
        XCTAssertEqual(Set(applied.note.relatedTaskIDs), Set([task.id, applied.tasks[0].id]))
        XCTAssertEqual(try service.undo(applied).relatedTaskIDs, [task.id])
    }

    func testPartialPortableArchiveAndMissingReferencesRemainEditableAfterTravel() throws {
        let prior = NSTimeZone.default
        defer { NSTimeZone.default = prior }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let db = try store()
        let service = MeetingService(database: db)
        let project = Project(name: "First edition")
        var task = WorkItem(title: "Review proof")
        task.projectID = project.id
        try db.save(project)
        try db.storeTask(task)
        let day = try XCTUnwrap(TaskCapture.date("2027-03-14"))
        let input = MeetingPrep(question: "Ready to print?", projectID: project.id, taskIDs: [task.id])
        var draft = try service.prepareAgenda(input).inserting(into: MeetingDraft(day: day))
        draft.title = "Print"
        let saved = try service.save(draft)
        let graph = try WorkspaceGraph(.read(from: db))
        let route = graph.route(from: WorkReference(.project, project.id), to: WorkReference(.note, draft.id))
        XCTAssertEqual(route?.count, 1)
        let bytes = try ArchiveIO.export(.json, from: db)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let target = try store()
        let preview = try ArchiveIO.preview(bytes, format: .json, in: target)
        XCTAssertEqual(preview.unresolvedLinks(in: [.notes]), 2)
        _ = try preview.merge()
        let moved = try XCTUnwrap(target.get(Note.self, id: saved.id))
        XCTAssertEqual(moved.displayMeeting?.day, TaskCapture.date("2027-03-14"))
        XCTAssertEqual(moved.displayMeeting?.preparation?.projectID, project.id)
        XCTAssertEqual(moved.relatedTaskIDs, [task.id])
        try target.delete(WorkItem.self, id: task.id)
        try target.delete(Project.self, id: project.id)
        var revised = MeetingDraft(note: moved)
        revised.meeting.discussion = "Discussed"
        let preserved = try MeetingService(database: target).save(revised)
        XCTAssertEqual(preserved.relatedTaskIDs, [task.id])
        var fixed = MeetingDraft(note: preserved)
        fixed.clearAgendaLinks()
        let final = try MeetingService(database: target).save(fixed)
        XCTAssertTrue(final.relatedTaskIDs.isEmpty)
        XCTAssertEqual(final.displayMeeting?.agenda, draft.meeting.agenda)
    }

    func testRejectMalformedRequestsAndProtectProjectUndo() throws {
        let db = try store()
        let service = MeetingService(database: db)
        for text in [" ", "Two\nlines", String(repeating: "x", count: 501), "Invalid\0"] {
            XCTAssertThrowsError(try service.prepareAgenda(MeetingPrep(question: text)))
        }
        for minutes in [9, 181, Int.max] {
            XCTAssertThrowsError(try service.prepareAgenda(MeetingPrep(question: "Goal?", minutes: minutes)))
        }
        let id = UUID()
        XCTAssertThrowsError(try MeetingPrep(question: "Goal?", taskIDs: [id, id]).validated())
        XCTAssertThrowsError(try MeetingPrep(question: "Goal?", noteIDs: (0..<9).map { _ in UUID() }).validated())
        let projects = ProjectPlanService(database: db)
        let outline = try ProjectPlanOutline.read("- Gather proofs", name: "Proofs")
        let receipt = try projects.apply(projects.preview(outline))
        let input = MeetingPrep(question: "Print now?", projectID: receipt.project.id)
        var draft = try service.prepareAgenda(input).inserting(into: MeetingDraft())
        draft.title = "Print"
        let note = try service.save(draft)
        XCTAssertThrowsError(try projects.undo(receipt))
        try LibraryDocuments.delete(note, in: db)
        try projects.undo(receipt)
        XCTAssertNil(try db.get(Project.self, id: receipt.project.id))
    }

    func testOnlyDirectlyRelatedReadingsAreSuggested() throws {
        let project = Project(name: "Field notes")
        var selected = WorkItem(title: "Print")
        selected.projectID = project.id
        var neighbor = WorkItem(title: "Book a courier")
        neighbor.completedAt = Date()
        neighbor.projectID = project.id
        var direct = Note(title: "Print")
        direct.taskID = selected.id
        var sameProject = Note(title: "Estimate")
        sameProject.taskID = neighbor.id
        var distant = Note(title: "Print")
        distant.links = [direct.id]
        distant.tags = ["Print"]
        let notes = [distant, sameProject, direct]
        let tasks = [selected, neighbor]
        let input = MeetingPrep(question: "Print?", projectID: project.id, taskIDs: [selected.id])
        XCTAssertEqual(input.suggestedReading(notes: notes, tasks: tasks), [direct, sameProject])
        XCTAssertTrue(input.noteIDs.isEmpty)
        XCTAssertTrue(MeetingPrep().suggestedReading(notes: notes, tasks: tasks).isEmpty)
    }

    func testHistoricalDraftAndUnsupportedLinks() throws {
        let db = try store()
        let service = MeetingService(database: db)
        var initial = MeetingDraft()
        initial.title = "Budget"
        let classic = try service.save(initial)
        let bytes = try Database.encoder().encode(classic)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("preparation"))
        let old = try Database.decoder().decode(Note.self, from: bytes)
        XCTAssertNotNil(old.displayMeeting)
        var tampered = MeetingDraft(note: old)
        let id = UUID()
        tampered.meeting.preparation = MeetingPrepLinks(projectID: nil, taskIDs: [id, id])
        XCTAssertThrowsError(try tampered.meeting.validate())
        tampered.meeting.preparation = MeetingPrepLinks(projectID: id, taskIDs: [])
        XCTAssertThrowsError(try service.save(tampered))
        XCTAssertEqual(try db.get(Note.self, id: old.id), old)
    }

    func testTemplateUndoCannotRemoveAnAgendaProject() throws {
        let db = try store()
        let service = MeetingService(database: db)
        let triage = Triage(database: db)
        let template = TriageTemplate(name: "Launch", rows: [TriageRow("Proof")])
        let created = try triage.create(template, start: Date(), destination: .newProject("Launch"))
        let project = try XCTUnwrap(created.newProject)
        let request = MeetingPrep(question: "Can we launch?", projectID: project.id)
        var draft = try service.prepareAgenda(request).inserting(into: MeetingDraft())
        draft.title = "Planning"
        let saved = try service.save(draft)
        XCTAssertThrowsError(try triage.undo(created))
        try LibraryDocuments.delete(saved, in: db)
        try triage.undo(created)
        XCTAssertNil(try db.get(Project.self, id: project.id))
    }
}
