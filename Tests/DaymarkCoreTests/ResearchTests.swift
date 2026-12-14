import XCTest
import DaymarkCore

final class ResearchTests: XCTestCase {
    private func makeDB() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("Research.sqlite"))
    }

    func testReadsStaticArticleWithUnicodeAndSkipsScripts() throws {
        let html = """
        <!DOCTYPE html><html><head><title>빛 &amp; Shade</title><style>head {color: red}</style></head>
        <body><header>Navigation links</header><main><nav>Menu</nav><article>
        <h1>North bank</h1><p>Hello, <em>Seoul</em> &amp; &#x1F600;.</p>
        <script>if(x<3){z="unused"}</script><p data-reason="a > b">두 번째 페이지</p>
        <aside>Subscribe now</aside><!-- comments --><img src="https://example.org/unrelated">
        </article><p>Related articles</p></main><footer>Footer</footer></body></html>
        """
        let url = try ResearchSources.articleURL("https://example.org/posts/test#credit")
        let note = try ResearchSources.article(data: Data(html.utf8), url: url)
        XCTAssertEqual(note.title, "빛 & Shade")
        XCTAssertEqual(note.sourceURL, "https://example.org/posts/test")
        XCTAssertEqual(note.body, "North bank\n\nHello, Seoul & 😀.\n\n두 번째 페이지")
        let plain = try ResearchSources.article(data: Data("a < b".utf8), url: url, mime: "text/plain")
        XCTAssertEqual(plain.body, "a < b")
        XCTAssertThrowsError(try ResearchSources.article(data: Data("<script>only()</script>".utf8), url: url))
        XCTAssertThrowsError(try ResearchSources.article(data: Data(), url: url, mime: "application/pdf"))
    }

    func testRestrictsArticleRequestsAndBoundaries() throws {
        for value in ["https://user:secret@example.org", "http://example.org", "file:///tmp/note",
                      "https://127.0.0.1/hello", "https://[::1]", "https://host.local/", "https://example.org:8443/",
                      "https://example.org?access_token=secret", "https://host.internal/news", "https://localhost/",
                      "https://example.org/path?X-Amz-Signature=secret"] {
            XCTAssertThrowsError(try ResearchSources.articleURL(value))
        }
        XCTAssertThrowsError(try ResearchSources.paste(title: "", body: "Quote"))
        XCTAssertThrowsError(try ResearchSources.paste(title: "Title", body: " "))
        XCTAssertThrowsError(try ResearchSources.paste(title: "Title", body: String(repeating: "s", count: ResearchSources.maxTextBytes + 1)))
        XCTAssertThrowsError(try ResearchSources.article(data: Data(repeating: 65, count: ResearchSources.maxResponseBytes + 1),
                                                          url: URL(string: "https://example.org")!))
    }

    func testCrossrefURLAndCitationWithoutArticleText() throws {
        let url = try ResearchPaper.endpoint(for: "C++ & cognition #1")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "api.crossref.org")
        XCTAssertEqual(components.queryItems?.first?.value, "C++ & cognition #1")
        XCTAssertTrue(url.absoluteString.contains("%2B"))
        XCTAssertThrowsError(try ResearchPaper.endpoint(for: "   "))
        let fixture = """
        {"message":{"items":[
          {"DOI":"10.1234/abcd","title":["<i>Memory</i> &amp; design"],"author":[{"given":"J","family":"Kim"}],
           "container-title":["Test journal"],"issued":{"date-parts":[[2025,4,15]]},"abstract":"An unrelated field"},
          {"DOI":"10.1234/ABCD","title":["Repeated DOI"]},
          {"DOI":"not-a-doi","title":["Malformed"]},{"DOI":"10.2345/zz","title":[]}
        ]}}
        """
        let papers = try ResearchPaper.parse(Data(fixture.utf8))
        XCTAssertEqual(papers.count, 1)
        let paper = try XCTUnwrap(papers.first)
        XCTAssertEqual(paper.title, "Memory & design")
        XCTAssertEqual(paper.authors, "J Kim")
        XCTAssertEqual(paper.year, 2025)
        XCTAssertEqual(paper.source.sourceURL, "https://doi.org/10.1234/abcd")
        XCTAssertTrue(paper.source.body.contains("Full text has not been imported."))
        XCTAssertFalse(paper.source.body.contains("unrelated"))
    }

    func testPageReferencesAndSelectionAreExact() throws {
        let pdf = try ResearchSources.pages(title: "", filename: "/private/folder/Study.pdf",
                                            pages: [(2,"Notes 🌿"),(3,""),(9,"오늘 빛을 따라 걷다.")], pageCount: 10)
        XCTAssertEqual(pdf.title, "Study")
        XCTAssertFalse(pdf.body.contains("/private"))
        XCTAssertFalse(pdf.body.contains("— Page 3 —"))
        let selection = (pdf.body as NSString).range(of: "빛을 따라")
        let mark = try ResearchHighlight(source: pdf, range: selection)
        XCTAssertEqual(mark.page, 9)
        XCTAssertEqual(mark.quote, "빛을 따라")
        XCTAssertThrowsError(try ResearchHighlight(source: pdf, range: NSRange(location: NSNotFound, length: 1)))
        XCTAssertThrowsError(try ResearchHighlight(source: pdf, range: NSRange(location: 0, length: 0)))
        XCTAssertThrowsError(try ResearchSources.pages(title: "Empty", filename: "x.pdf", pages: [(1, "   ")], pageCount: 1))
    }

    func testResearchWritesCitedRevisionsAndPreservesOriginalNotes() throws {
        let db = try makeDB()
        let service = ResearchService(database: db)
        let task = WorkItem(title: "Make a decision")
        try db.save(task)
        let id = try service.saveQuestion(title: "Where is the evidence?", taskID: task.id)
        func current() throws -> ResearchQuestion { try XCTUnwrap(db.get(ResearchQuestion.self, id: id)) }
        let first = try ResearchSources.pages(title: "Walk", filename: "notes.pdf", pages: [(7, "Light at noon.")], pageCount: 8)
        try service.addSource(first, to: current())
        let second = try ResearchSources.paste(title: "Library note", body: "A morning walk", source: "https://example.org/walk")
        try db.save(second)
        try service.attach([second.id, second.id], to: current())
        XCTAssertEqual(try current().sourceIDs, [first.id, second.id])
        XCTAssertEqual(try db.get(Note.self, id: first.id)?.taskID, task.id)
        XCTAssertNil(try db.get(Note.self, id: second.id)?.taskID)
        try service.review(first.id, in: current(), reviewed: true)
        try service.review(second.id, in: current(), reviewed: true)
        let quote = (first.body as NSString).range(of: "Light at noon.")
        try service.highlight(first, in: current(), range: quote, comment: "Try the bridge.")
        XCTAssertThrowsError(try service.highlight(first, in: current(), range: quote, comment: "Again"))
        let result = try service.synthesize("Visit at noon [1].", for: current())
        XCTAssertTrue(result.body.contains("Light at noon. [1, p. 7]"))
        XCTAssertTrue(result.body.contains("Try the bridge."))
        XCTAssertTrue(result.body.contains("[2] Library note\nhttps://example.org/walk"))
        XCTAssertEqual(result.links, [first.id, second.id])
        XCTAssertEqual(result.taskID, task.id)
        let next = try service.synthesize("Reconsider [2].", for: current(), includeHighlights: false)
        XCTAssertNotEqual(next.id, result.id)
        XCTAssertEqual(next.links.last, result.id)
        XCTAssertFalse(next.body.contains("## Highlights"))
        XCTAssertEqual(try current().synthesisID, next.id)
        try service.detach(first.id, from: current())
        XCTAssertTrue(try current().highlights.isEmpty)
        XCTAssertFalse(try current().reviewedIDs.contains(first.id))
        try service.delete(current())
        XCTAssertEqual(try db.all(Note.self).count, 4)
        XCTAssertNotNil(try db.get(WorkItem.self, id: task.id))
    }

    func testQuestionConflictsAndAtomicSourceImport() throws {
        let db = try makeDB()
        let service = ResearchService(database: db)
        let id = try service.saveQuestion(title: "First?", taskID: nil)
        let initial = try XCTUnwrap(db.get(ResearchQuestion.self, id: id))
        let first = try ResearchSources.paste(title: "One", body: "Hello", source: "https://example.org")
        try service.addSource(first, to: initial)
        let updated = try XCTUnwrap(db.get(ResearchQuestion.self, id: id))
        let second = try ResearchSources.paste(title: "Two", body: "World", source: "https://example.org")
        XCTAssertThrowsError(try service.addSource(second, to: initial))
        XCTAssertThrowsError(try service.addSource(second, to: updated))
        XCTAssertNil(try db.get(Note.self, id: second.id))
        var changed = first
        changed.body = "Edited elsewhere"
        try db.save(changed)
        XCTAssertThrowsError(try service.highlight(first, in: updated, range: NSRange(location: 0, length: 5), comment: ""))
        XCTAssertThrowsError(try service.delete(initial))
        XCTAssertNotNil(try db.get(ResearchQuestion.self, id: id))
    }

    func testCitationsStayNumberedWhenSourceIsMissing() throws {
        let db = try makeDB()
        let service = ResearchService(database: db)
        let note = Note(title: "The remaining source", body: "Some evidence.")
        try db.save(note)
        var q = ResearchQuestion(title: "Does this work?")
        q.sourceIDs = [UUID(),note.id]
        try db.save(q)
        let answer = try service.synthesize("Yes [2].", for: q)
        XCTAssertTrue(answer.body.contains("[2] The remaining source"))
        XCTAssertTrue(answer.body.contains("[1] Missing source (source removed)"))
        XCTAssertEqual(answer.links, [note.id])
    }

    func testAgentHandoffIsBoundedAndFavorsReviewedSources() throws {
        let all = (1...12).map { Note(title: "Source \($0)") }
        let map = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        var question = ResearchQuestion(title: "Which source?", taskID: UUID())
        question.sourceIDs = all.map(\.id) + [UUID()]
        question.reviewedIDs = [all.last!.id]
        let request = question.request(in: map, includeTask: false)
        XCTAssertEqual(request.role, .researcher)
        XCTAssertEqual(request.noteIDs.count, AgentService.noteLimit)
        XCTAssertEqual(request.noteIDs.first, all.last!.id)
        XCTAssertNil(request.taskID)
        XCTAssertFalse(request.prompt.contains("Source 12"))
    }
}
