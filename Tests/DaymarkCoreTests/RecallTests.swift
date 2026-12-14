import XCTest
@testable import DaymarkCore

final class RecallTests: XCTestCase {
    private func excerpt(_ range: RecallRange, _ string: String) throws -> String {
        let indices = try XCTUnwrap(Range(range.nsRange, in: string))
        return String(string[indices])
    }

    func testKoreanEmojiAccentAndWindowsLinesAreVerbatim() throws {
        let korean = "일정".decomposedStringWithCanonicalMapping
        let note = Note(title: "동해", body: "낮의 빛\r\n\r\n  🕊️ \(korean)을 바꿔요. Café tomorrow.  \r\n마무리")
        let page = try RecallSearch.find("일정 cafe", notes: [note])
        let hit = try XCTUnwrap(page.items.first)
        XCTAssertEqual(hit.citation.line, 3)
        XCTAssertEqual(hit.kind, .terms)
        XCTAssertEqual(try hit.highlights.map { try excerpt($0, hit.citation.quote) }, [korean, "Café"])
        XCTAssertEqual(try excerpt(hit.citation.range, note.body).utf8.map { $0 }, hit.citation.quote.utf8.map { $0 })
        XCTAssertEqual(hit.citation.quote, "🕊️ \(korean)을 바꿔요. Café tomorrow.")
        let checked = try RecallInspection(anchor: hit.id, source: note)
        XCTAssertEqual(checked.before + checked.citation.quote + checked.after, note.body)
        XCTAssertEqual(try RecallSearch.find("🕊️", notes: [note]).items.first?.id, hit.id)
    }

    func testPhrasePriorityAndTagScope() throws {
        var near = Note(title: "Draft", body: "The first ferry crosses the river.")
        near.updatedAt = Date(timeIntervalSince1970: 1)
        near.tags = ["Field"]
        let loose = Note(title: "Source", body: "The ferry leaves first.")
        let far = Note(title: "Unrelated", body: "first\n\nferry")
        let all = try RecallSearch.find("first ferry", notes: [loose, far, near, near])
        XCTAssertEqual(all.items.map(\.citation.noteID), [near.id, loose.id])
        XCTAssertEqual(all.items.first?.highlights.count, 1)
        XCTAssertEqual(all.items.last?.highlights.count, 2)
        XCTAssertEqual(try RecallSearch.find("“first ferry”", notes: [loose, near]).items.map(\.citation.noteID), [near.id])
        XCTAssertEqual(try RecallSearch.find("ferry #Fi", notes: [loose, near]).items.map(\.citation.noteID), [near.id])
        XCTAssertEqual(try RecallSearch.find("#field", notes: [loose, near]).items.first?.kind, .tag)
        XCTAssertEqual(try RecallSearch.find("\"#field\"", notes: [near]).total, 0)
        XCTAssertEqual(try RecallSearch.find("first draft", notes: [near]).items.first?.kind, .titleAndText)
        XCTAssertEqual(try RecallSearch.find("Draft", notes: [near]).items.first?.citation.field, .title)
        XCTAssertTrue(try RecallSearch.find("zero", notes: []).items.isEmpty)
    }

    func testRefusesInvalidOrEditedAnchors() throws {
        var note = Note(title: "Å", body: "café 🐧\nUnrelated changes")
        let passage = try XCTUnwrap(RecallSearch.find("café", notes: [note]).items.first)
        let other = Note(title: note.title, body: note.body)
        XCTAssertThrowsError(try RecallInspection(anchor: passage.id, source: other))
        let tampered = passage.id.replacingOccurrences(of: ".body.0.", with: ".body.1.")
        XCTAssertThrowsError(try RecallInspection(anchor: tampered, source: note))
        XCTAssertThrowsError(try RecallInspection(anchor: String(passage.id.dropLast()), source: note))
        XCTAssertThrowsError(try RecallInspection(anchor: passage.id, source: note, context: 801))
        note.body = note.body.decomposedStringWithCanonicalMapping
        XCTAssertThrowsError(try RecallInspection(anchor: passage.id, source: note))
        note.body = "café 🐧\nChanged elsewhere"
        XCTAssertThrowsError(try RecallInspection(anchor: passage.id, source: note))
        for value in ["", "r1.", "r1.\(note.id).body.\(Int.max).2." + String(repeating: "0", count: 64)] {
            XCTAssertThrowsError(try RecallInspection(anchor: value, source: note))
        }
    }

    func testVerifyingAfterReopenAndDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("recall.sqlite")
        let left = try Database(url: url)
        let right = try Database(url: url)
        let note = Note(title: "Cover", body: "Next edition\na blue cover\n\nBooklet.")
        try left.save(note)
        let hit = try XCTUnwrap(RecallSearch.find("blue", notes: left.all(Note.self)).items.first)
        let result = try RecallInspection(anchor: hit.id, in: right, context: 0)
        XCTAssertEqual(result.before, "")
        XCTAssertEqual(result.after, "")
        XCTAssertEqual(result.citation, hit.citation)
        XCTAssertTrue(result.clippedAfter && result.clippedBefore)
        XCTAssertEqual(try DaymarkLink(url: XCTUnwrap(URL(string: result.citation.noteLink))), .record(.note, note.id))
        try left.delete(Note.self, id: note.id)
        XCTAssertThrowsError(try RecallInspection(anchor: hit.id, in: right))
    }

    func testStrictScopeOneHopDirectionAndNoTagLeakage() throws {
        let project = Project(name: "Book")
        var task = WorkItem(title: "Order")
        task.projectID = project.id
        let other = WorkItem(title: "Other")
        var root = Note(title: "Page", body: "Blue ink")
        var peer = Note(title: "Proof", body: "Print tomorrow")
        var next = Note(title: "Unrelated", body: "Print Tuesday")
        var outsider = Note(title: "Restricted", body: "Private")
        var suggestion = Note(title: "Other project text", body: "Not a link")
        root.tags = ["binding"]
        suggestion.tags = root.tags
        root.taskID = task.id
        peer.taskID = task.id
        outsider.taskID = other.id
        suggestion.taskID = task.id
        root.links = [peer.id]
        outsider.links = [root.id]
        next.links = [peer.id]
        let notes = [root, peer, next, outsider, suggestion]
        let tasks = [task, other]
        XCTAssertTrue(try RecallSearch.find("ink", notes: notes).linked.isEmpty)
        let linked = try RecallSearch.find("ink", notes: notes, includeLinks: true)
        XCTAssertEqual(linked.linked.map(\.citation.noteID), [peer.id, outsider.id])
        XCTAssertEqual(linked.linked.map(\.link?.kind), [.link, .backlink])
        XCTAssertTrue(linked.linked.allSatisfy { $0.kind == .context && $0.link?.from == root.id })
        for scope in [RecallScope.task(task.id), .project(project.id)] {
            let restricted = try RecallSearch.find("ink", notes: notes, tasks: tasks, projects: [project],
                                                  scope: scope, includeLinks: true)
            XCTAssertEqual(restricted.linked.map(\.citation.noteID), [peer.id])
            let none = try RecallSearch.find("Private", notes: notes, tasks: tasks, projects: [project],
                                            scope: scope, includeLinks: true)
            XCTAssertEqual(none.total, 0)
            XCTAssertTrue(none.linked.isEmpty)
        }
        XCTAssertTrue(try RecallSearch.find("ink #bind", notes: notes, includeLinks: true).linked.isEmpty)
        XCTAssertThrowsError(try RecallSearch.find("ink", notes: notes, scope: .note(UUID())))
        XCTAssertThrowsError(try RecallSearch.find("ink", notes: notes, scope: .task(task.id)))
        XCTAssertThrowsError(try RecallScope(noteID: root.id, taskID: task.id))
    }

    func testAmbiguousWrittenReferencesAndDeduplication() throws {
        let source = Note(title: "Course", body: "Booklet [[A]]")
        let a = Note(title: "A", body: "Read")
        let b = Note(title: "a", body: "Different source")
        XCTAssertTrue(try RecallSearch.find("Booklet", notes: [source,a,b], includeLinks: true).linked.isEmpty)
        XCTAssertEqual(try RecallSearch.find("Booklet", notes: [source,a], includeLinks: true).linked.first?.link?.kind, .reference)
        var also = Note(title: "Second", body: "Booklet")
        also.links = [a.id, source.id]
        let page = try RecallSearch.find("Booklet", notes: [source,a,also], includeLinks: true)
        XCTAssertEqual(page.linked.map(\.citation.noteID), [a.id])
        let ordered = try RecallSearch.find("Booklet", notes: [a,also,source], includeLinks: true)
        XCTAssertEqual(ordered, page)
    }

    func testLongParagraphPaginationAndCitationBoundaries() throws {
        let repeated = String(repeating: "📚 Call on Tuesday\n", count: 15)
        let note = Note(title: "Log", body: repeated)
        let ranked = try RecallSearch.find("call", notes: [note])
        XCTAssertEqual(ranked.total, 3)
        XCTAssertEqual(ranked.clippedNotes, 1)
        let page = try RecallSearch.find("call", notes: [note], scope: .note(note.id), limit: 2, offset: 10)
        XCTAssertEqual(page.total, 15)
        XCTAssertEqual(page.items.map(\.citation.line), [11,12])
        XCTAssertEqual(page.nextOffset, 12)
        XCTAssertNotEqual(page.items.first?.id, page.items.last?.id)
        let tail = try RecallSearch.find("call", notes: [note], scope: .note(note.id), limit: 2, offset: 14)
        XCTAssertNil(tail.nextOffset)
        let body = "target " + String(repeating: "👩🏽‍🎨", count: 430) + "final test target" + String(repeating: "👋", count: 220)
        let long = Note(title: "Test", body: body)
        let match = try XCTUnwrap(RecallSearch.find("target final", notes: [long]).items.first)
        XCTAssertEqual(match.kind, .terms)
        XCTAssertTrue(match.citation.quote.contains("final test target"))
        XCTAssertLessThanOrEqual(match.citation.range.length, 440)
        XCTAssertEqual(try excerpt(match.citation.range, long.body), match.citation.quote)
        let inspection = try RecallInspection(anchor: match.id, source: long, context: 40)
        XCTAssertTrue(inspection.clippedAfter && inspection.clippedBefore)
        XCTAssertEqual(inspection.before.count, 40)
    }

    func testPDFPageMatchesResearchAndURLsAreChecked() throws {
        var pdf = try ResearchSources.pages(title: "Birds", filename: "proof.pdf",
                                           pages: [(3,"Gulls"),(6,"Sparrows live here")], pageCount: 30)
        pdf.sourceURL = "file:///invalid"
        let hit = try XCTUnwrap(RecallSearch.find("sparrows", notes: [pdf]).items.first)
        XCTAssertEqual(hit.citation.page, 6)
        XCTAssertNil(hit.citation.sourceURL)
        let mark = try ResearchHighlight(source: pdf, range: hit.citation.range.nsRange)
        XCTAssertEqual(mark.quote, hit.citation.quote)
        XCTAssertEqual(mark.page, hit.citation.page)
        pdf.sourceURL = "https://example.org/book"
        XCTAssertEqual(try RecallSearch.find("sparrows", notes: [pdf]).items.first?.citation.sourceURL, pdf.sourceURL)
    }

    func testOnlySelectedTextIsCopiedOrDrafted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("recall.sqlite"))
        var note = Note(title: "Interview", body: "Private aside\nQuoted part only\nPrivate follow-up")
        note.sourceURL = "https://example.org/archive"
        try db.save(note)
        let hit = try XCTUnwrap(RecallSearch.find("quoted", notes: db.all(Note.self)).items.first)
        let selection = try RecallSelection(anchors: [hit.id], in: db)
        XCTAssertTrue(selection.citedText.contains("Quoted part only"))
        XCTAssertTrue(selection.citedText.contains("Line 2"))
        XCTAssertTrue(selection.citedText.contains("https://example.org/archive"))
        XCTAssertFalse(selection.citedText.contains("Private"))
        let draft = try selection.request()
        XCTAssertTrue(draft.prompt.contains("Quoted part only"))
        XCTAssertFalse(draft.prompt.contains("Private"))
        XCTAssertFalse(draft.prompt.contains("example.org"))
        XCTAssertFalse(draft.prompt.contains(note.id.uuidString))
        XCTAssertTrue(draft.noteIDs.isEmpty)
        XCTAssertNil(draft.taskID)
        XCTAssertThrowsError(try RecallSelection(anchors: [], in: db))
        XCTAssertThrowsError(try RecallSelection(anchors: [hit.id, hit.id], in: db))
        note.title = "Renamed"
        try db.save(note)
        XCTAssertThrowsError(try RecallSelection(anchors: [hit.id], in: db))
    }

    func testBoundsAndMalformedQuestions() throws {
        for query in [" ", "\"", "\"abc", "“a\nb”", String(repeating: "w", count: 241),
                      (1...13).map(String.init).joined(separator: " ")] {
            XCTAssertThrowsError(try RecallSearch.find(query, notes: []))
        }
        XCTAssertThrowsError(try RecallSearch.find("x", notes: [], offset: -1))
        XCTAssertThrowsError(try RecallSearch.find("x", notes: [], limit: 25))
        XCTAssertThrowsError(try RecallSearch.find("x", notes: [], limit: 0))
    }
}
