import XCTest
@testable import DaymarkCore

final class ResearchCitationTests: XCTestCase {
    private func workspace() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("citations.sqlite"))
    }

    func testCitationMarkersPreserveKoreanTextEmojiCodeAndLinks() throws {
        let tick = String(UnicodeScalar(96))
        let text = """
        사진 📸 [2]. \(tick)example [9]\(tick) [3, p. 16].
        [[4]] \\[5] [6](https://example.org) ![7](image)
        ~~~
        [8]
        ~~~
        🔎 [?12] and [2]
        """
        let view = ResearchCitations(text)
        XCTAssertEqual(view.marks.map(\.number), [2,3,12,2])
        XCTAssertEqual(view.marks.map(\.line), [1,1,6,6])
        XCTAssertEqual(view.marks[1].page, 16)
        XCTAssertTrue(view.marks[2].unresolved)
        XCTAssertEqual(view.replacingAll { _ in nil }, text)
        XCTAssertEqual(try view.replacing(view.marks[1], with: 4), text.replacingOccurrences(of: "[3, p. 16]", with: "[4]"))
        let updated = try view.replacing(view.marks[0], with: 1)
        XCTAssertTrue(updated.hasPrefix("사진 📸 [1]"))
        XCTAssertTrue(updated.hasSuffix("and [2]"))
        let snippet = view.surrounding(view.marks[3])
        XCTAssertTrue(snippet.before.contains("🔎 [?12] and "))
        XCTAssertFalse(snippet.before.hasSuffix("[2]"))
    }

    func testCitationRebaseAfterDetachAndSourceEdits() throws {
        let db = try workspace()
        let service = ResearchService(database: db)
        let first = Note(title: "Identical", body: "A")
        var second = Note(title: "Identical", body: "B")
        let third = Note(title: "Field notes", body: "C")
        for note in [first, second, third] { try db.save(note) }
        var q = ResearchQuestion(title: "Where?")
        q.sourceIDs = [first.id, second.id, third.id]
        try db.save(q)
        let body = "서울 [1]. 장소 [2].\n\n## Sources\n\n[1] Original heading. Ferry [3, p. 8]."
        let answer = try service.synthesize(body, for: q)
        q = try XCTUnwrap(db.get(ResearchQuestion.self, id: q.id))
        try service.detach(first.id, from: q)
        second.body = "Edited."
        try db.save(second)
        q = try XCTUnwrap(db.get(ResearchQuestion.self, id: q.id))
        let latest = try ResearchRevision(answer: answer, question: q, notes: [second.id: second, third.id: third])
        XCTAssertEqual(latest.text, "서울 [?1]. 장소 [1].\n\n## Sources\n\n[?1] Original heading. Ferry [2, p. 8].")
        XCTAssertEqual(latest.changed, Set([second.id]))
        XCTAssertEqual(latest.remapped, 2)
        XCTAssertEqual(latest.uncertain, 2)
        XCTAssertThrowsError(try service.synthesize(latest.text, for: q))
        let original = try XCTUnwrap(db.get(Note.self, id: answer.id))
        XCTAssertEqual(original.body, answer.body)
        let resolved = latest.text.replacingOccurrences(of: "[?1]", with: "[2]")
        let next = try service.synthesize(resolved, for: q)
        XCTAssertTrue(next.links.contains(answer.id))
    }

    func testCitationReviewRequiresCurrentContentAndPreservesPriorDraft() throws {
        let db = try workspace()
        var source = Note(title: "Clock", body: "7 AM")
        try db.save(source)
        var q = ResearchQuestion(title: "Timing")
        q.sourceIDs = [source.id]
        try db.save(q)
        let old = [source.id: source]
        let signature = old.mapValues(ResearchBibliography.fingerprint)
        source.body = "9 AM"
        try db.save(source)
        let service = ResearchService(database: db)
        XCTAssertThrowsError(try service.synthesize("7 AM [1]", for: q, reviewedSources: signature))
        let notes = try db.all(Note.self)
        XCTAssertEqual(notes.count, 1)
        let view = try ResearchRevision(text: "7 AM [1]", previous: q, priorNotes: old, question: q, notes: [source.id: source])
        XCTAssertEqual(view.text, "7 AM [1]")
        XCTAssertEqual(view.changed, [source.id])
        try db.delete(Note.self, id: source.id)
        XCTAssertThrowsError(try service.synthesize("Starts at 9 AM [1]", for: q))
    }

    func testCitationAgentAndLegacyDraftsDoNotGuess() throws {
        let answer = Note(title: "Answer", body: "Old [1]\n\n## Sources\n\n[1] Example")
        let source = Note(title: "Example")
        var q = ResearchQuestion(title: "Which?")
        q.synthesisID = answer.id
        q.sourceIDs = [source.id]
        let revision = try ResearchRevision(answer: answer, question: q, notes: [source.id: source])
        XCTAssertFalse(revision.recognized)
        XCTAssertEqual(revision.text, "Old [?1]")
        let proposed = try ResearchRevision.unverified("Claim [1]. Detail [1, p. 7].")
        XCTAssertEqual(proposed, "Claim [?1]. Detail [?1, p. 7].")
        XCTAssertThrowsError(try ResearchRevision.unverified(String(repeating: "[1] ", count: 2_001)))
    }

    func testCitationRevisionDoesNotSilentlyReuseEditedBibliography() throws {
        let db = try workspace()
        let source = Note(title: "A source")
        try db.save(source)
        var q = ResearchQuestion(title: "What?")
        q.sourceIDs = [source.id]
        try db.save(q)
        var answer = try ResearchService(database: db).synthesize("Original [1]", for: q)
        q = try XCTUnwrap(db.get(ResearchQuestion.self, id: q.id))
        answer.body = "My edit [1]\n\n## Sources\n\n[1] My edit"
        let draft = try ResearchRevision(answer: answer, question: q, notes: [source.id: source])
        XCTAssertEqual(draft.text, "My edit [?1]")
        XCTAssertEqual(draft.uncertain, 1)
    }
}
