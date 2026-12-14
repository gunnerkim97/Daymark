import XCTest
@testable import DaymarkCore

final class DecisionTests: XCTestCase {
    private func service() throws -> DecisionService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try DecisionService(database: Database(url: folder.appendingPathComponent("decisions.sqlite")))
    }

    private func draft(_ prior: Note? = nil, evidence: [Note] = []) -> DecisionDraft {
        var value = DecisionDraft(replacing: prior, evidence: evidence)
        value.title = prior == nil ? "Send three samples" : "Send one sample"
        value.topic = "Paper selection"
        value.rationale = "The printer approved this."
        value.reviewOn = TaskCapture.date("2027-01-05")
        return value
    }

    func testHistorySurvivesRelaunchAndUndoRestoresOriginal() throws {
        let log = try service()
        let db = log.database
        let first = try log.apply(log.preview(draft()))
        let next = try log.preview(draft(first.note))
        let replacement = try log.apply(next)
        let reopened = try Database(url: db.url)
        let index = DecisionIndex(notes: try reopened.all(Note.self))
        XCTAssertEqual(index.latest.map(\.id), [replacement.note.id])
        XCTAssertEqual(index.state(of: first.note), .replaced)
        XCTAssertEqual(index.state(of: replacement.note), .current)
        XCTAssertEqual(index.history(of: first.note).map(\.id), [replacement.note.id, first.note.id])
        XCTAssertEqual(index.byID[first.note.id]?.decision?.replacedBy, replacement.note.id)
        XCTAssertEqual(replacement.note.links, [first.note.id])
        XCTAssertFalse(index.due(first.note, now: TaskCapture.date("2027-01-06")!))
        XCTAssertFalse(index.due(replacement.note, now: TaskCapture.date("2027-01-04")!))
        XCTAssertTrue(index.due(replacement.note, now: TaskCapture.date("2027-01-05")!))
        XCTAssertThrowsError(try log.preview(draft(first.note)))
        XCTAssertThrowsError(try log.undo(first))
        try log.undo(replacement)
        let restored = try XCTUnwrap(db.get(Note.self, id: first.note.id))
        XCTAssertNil(restored.decision?.replacedBy)
        XCTAssertEqual(DecisionIndex(notes: [restored]).state(of: restored), .current)
        try log.undo(first)
        XCTAssertEqual(try db.all(Note.self).count, 0)
    }

    func testEvidenceChecksBodyTitleAndURLWithoutCopyingPrivateSource() throws {
        let log = try service()
        var source = Note(title: "Proof", body: "Private source contents")
        try log.database.save(source)
        let value = draft(evidence: [source])
        let review = try log.preview(value)
        let encoded = try Database.encoder().encode(review)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(source.body))
        let reference = try XCTUnwrap(value.sources.first)
        source.tags = ["new"]
        XCTAssertTrue(reference.matches(source))
        source.body += " changed"
        XCTAssertFalse(reference.matches(source))
        try log.database.save(source)
        XCTAssertThrowsError(try log.apply(review))
        let fresh = try log.preview(draft(evidence: [source]))
        source.sourceURL = "https://example.com/print"
        try log.database.save(source)
        XCTAssertThrowsError(try log.apply(fresh))
        XCTAssertThrowsError(try log.preview(draft(evidence: [source, source])))
        let current = try log.preview(draft(evidence: [source]))
        try log.database.delete(Note.self, id: source.id)
        XCTAssertThrowsError(try log.apply(current))
        XCTAssertEqual(try log.database.all(Note.self).count, 0)
    }

    func testEditingOriginalAndDeletingLinkedWorkAreGuarded() throws {
        let log = try service()
        let db = log.database
        var task = WorkItem(title: "Confirm stock")
        try db.storeTask(task)
        var value = draft()
        value.taskID = task.id
        let review = try log.preview(value)
        task.title += " again"
        try db.storeTask(task)
        XCTAssertThrowsError(try log.apply(review))
        let receipt = try log.apply(log.preview(value))
        let before = try XCTUnwrap(db.get(Note.self, id: receipt.note.id))
        XCTAssertEqual(before.taskID, task.id)
        var edited = before
        edited.body = "A different reason"
        XCTAssertThrowsError(try LibraryDocuments.save(edited, replacing: before, in: db))
        var reference = Note(title: "Important")
        reference.links = [before.id]
        try db.save(reference)
        XCTAssertThrowsError(try log.undo(receipt))
        XCTAssertEqual(try db.get(Note.self, id: before.id), before)
    }

    func testRetireAndReopenTrackSeparateReasons() throws {
        let log = try service()
        var initial = draft()
        initial.retired = true
        XCTAssertThrowsError(try log.preview(initial))
        let first = try log.apply(log.preview(draft())).note
        var retire = draft(first)
        retire.retired = true
        XCTAssertThrowsError(try log.preview(retire))
        retire.reviewOn = nil
        let retired = try log.apply(log.preview(retire)).note
        let index = DecisionIndex(notes: try log.database.all(Note.self))
        XCTAssertEqual(index.state(of: retired), .retired)
        XCTAssertFalse(index.due(retired))
        let reopened = try log.apply(log.preview(draft(retired))).note
        let fresh = DecisionIndex(notes: try log.database.all(Note.self))
        XCTAssertEqual(fresh.state(of: retired), .replaced)
        XCTAssertEqual(fresh.state(of: reopened), .current)
        XCTAssertEqual(reopened.decision?.number, 3)
    }

    func testCurrentContextAndBriefingAfterRevision() throws {
        let log = try service()
        let db = log.database
        let source = Note(title: "Paper samples", body: "private-source-body")
        try db.save(source)
        let first = try log.apply(log.preview(draft(evidence: [source]))).note
        let revised = try log.apply(log.preview(draft(first))).note
        let records = try db.all(Note.self)
        let library = LibraryIndex(notes: records)
        let history = library.context(query: "", noteID: first.id)
        XCTAssertEqual(history.first?.origin, "Decision v1 (replaced)")
        XCTAssertTrue(history.contains { $0.id == revised.id && $0.origin == "Decision v2 (current)" })
        XCTAssertEqual(library.related(to: first.id).first(where: { $0.id == source.id })?.reason, "Cited as evidence")
        XCTAssertEqual(library.related(to: source.id).first?.reason, "Cited by decision")
        XCTAssertEqual(library.related(to: revised.id).first?.reason, "Previous decision")
        let message = try AgentService(database: db).message(for: AgentRequest(prompt: "Compare the choices", noteIDs: [first.id, revised.id]))
        XCTAssertTrue(message.contains("Decision v1 (replaced)"))
        XCTAssertTrue(message.contains("Decision v2 (current)"))
        XCTAssertFalse(message.contains(source.body))
        let today = TaskCapture.date("2027-01-06")!
        let snapshot = BriefSnapshot(day: today, plan: nil, tasks: [], projects: [], agents: [], routines: [],
                                     now: today, decisions: DecisionIndex(notes: records))
        XCTAssertEqual(snapshot.pending.map(\.reason), [.decisionReview])
        XCTAssertEqual(snapshot.pending.first?.source, revised.id)
    }

    func testTwoIndependentRevisionsDoNotResolveArbitrarily() throws {
        let log = try service()
        let first = try log.apply(log.preview(draft())).note
        let second = try log.apply(log.preview(draft(first))).note
        var other = second
        other.id = UUID()
        other.title = "Different choice"
        try log.database.save(other)
        let index = DecisionIndex(notes: try log.database.all(Note.self))
        XCTAssertEqual(index.state(of: second), .unresolved)
        XCTAssertEqual(index.state(of: other), .unresolved)
        XCTAssertThrowsError(try log.preview(draft(second)))
        XCTAssertThrowsError(try log.preview(draft(other)))
    }
}
