import XCTest
import DaymarkCore

final class LibraryTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func database() throws -> Database {
        try Database(url: folder().appendingPathComponent("test.sqlite"))
    }

    func testGraphShowsEvidenceWithoutDuplicatesOrSelfLinks() {
        var a = Note(title: "Root", body: "[[ text ]] [[TEXT]] [[Root]] [[Not found]]")
        var b = Note(title: "Linked")
        var c = Note(title: "Text")
        var d = Note(title: "Incoming")
        var e = Note(title: "Suggested")
        var f = Note(title: "Other")
        a.links = [b.id, b.id, a.id, UUID()]
        a.tags = ["news", "project"]
        b.links = [a.id]
        c.tags = ["NEWS"]
        d.links = [a.id]
        e.tags = ["News", "project"]
        a.taskID = UUID()
        f.taskID = a.taskID
        let index = LibraryIndex(notes: [a, b, c, d, e, f, e])
        XCTAssertEqual(index.notes.count, 6)
        XCTAssertEqual(index.linkedCount(for: a.id), 3)
        XCTAssertEqual(index.related(to: a.id).map(\.kind), [.reciprocal, .reference, .backlink, .sharedTask, .sharedTag])
        XCTAssertEqual(index.related(to: a.id, includeSuggestions: false).map(\.id), [b.id, c.id, d.id])
        XCTAssertEqual(index.related(to: c.id).first?.kind, .mentionedBy)
        XCTAssertEqual(index.related(to: d.id).first?.kind, .link)
        XCTAssertEqual(index.related(to: UUID()), [])
    }

    func testAmbiguousTitlesNeverSilentlyPickOneNote() {
        var parent = Note(title: "Decision", body: "[[Launch]]")
        let original = Note(title: "Launch")
        var duplicate = Note(title: "LAUNCH")
        XCTAssertEqual(LibraryIndex(notes: [parent, original]).resolve(title: " launch "), original.id)
        let ambiguous = LibraryIndex(notes: [parent, original, duplicate])
        XCTAssertNil(ambiguous.resolve(title: "launch"))
        XCTAssertEqual(ambiguous.linkedCount(for: parent.id), 0)
        parent.links = [duplicate.id]
        duplicate.title = "Release"
        parent.body = ""
        XCTAssertEqual(LibraryIndex(notes: [parent, original, duplicate]).related(to: parent.id).first?.id, duplicate.id)
    }

    func testRelatedLimitPreservesEvidenceAndSuggestionOrder() {
        var root = Note(title: "Paper", body: "[[Guide]]")
        let guide = Note(title: "Guide")
        root.tags = ["print", "shop"]
        root.taskID = UUID()
        var linkedTask = Note(title: "Task notes")
        linkedTask.taskID = root.taskID
        linkedTask.tags = ["print"]
        var older = Note(title: "Old stock")
        older.tags = ["PRINT", "print", "Shop"]
        older.updatedAt = .distantPast
        var recent = Note(title: "New stock")
        recent.tags = ["print"]
        var another = Note(title: "Vendor")
        another.tags = ["shop"]
        let index = LibraryIndex(notes: [root, older, another, linkedTask, guide, recent])
        let all = index.related(to: root.id)
        XCTAssertEqual(all.map(\.id), [guide.id, linkedTask.id, recent.id, older.id, another.id])
        XCTAssertEqual(all.map(\.kind), [.reference, .sharedTask, .sharedTag, .sharedTag, .sharedTag])
        XCTAssertEqual(all[3].reason, "Also tagged #print")
        for limit in -1...8 {
            XCTAssertEqual(index.related(to: root.id, limit: limit), Array(all.prefix(max(0, limit))))
        }
        XCTAssertEqual(index.related(to: root.id, includeSuggestions: false, limit: 3), Array(all.prefix(1)))
    }

    func testSearchCoversKoreanTagsFieldsAndBoundaries() {
        var primary = Note(title: "Résumé", body: "일정 확인")
        primary.tags = ["Planning"]
        primary.updatedAt = .distantPast
        var secondary = Note(title: "Plan", body: "My resume")
        secondary.sourceURL = "https://example.org/doc"
        let index = LibraryIndex(notes: [primary, secondary])
        XCTAssertEqual(index.search("resume").map(\.id), [primary.id, secondary.id])
        XCTAssertEqual(index.search("일정 #plan").map(\.id), [primary.id])
        XCTAssertEqual(index.search("#plan").map(\.id), [primary.id])
        XCTAssertEqual(index.search("example.org").map(\.id), [secondary.id])
        XCTAssertTrue(index.search("", limit: -1).isEmpty)
        XCTAssertEqual(index.search("", limit: 1).map(\.id), [secondary.id])
        XCTAssertEqual(LibraryIndex.snippet("abc", length: 0), "")
        XCTAssertEqual(LibraryIndex.snippet("abc", length: 1), "…")
        XCTAssertTrue(LibraryIndex.snippet(String(repeating: "a", count: 340) + " 일정", query: "일정", length: 18).contains("일정"))
    }

    func testScopedContextRestrictsTraversalAndTextBudget() {
        var root = Note(title: "Launch", body: String(repeating: "🗺️", count: 1000) + " today")
        var neighbor = Note(title: "Dates", body: "December")
        let distant = Note(title: "Second hop")
        var other = Note(title: "Private")
        root.taskID = UUID()
        root.links = [neighbor.id]
        root.tags = ["work"]
        root.sourceURL = "https://example.org/plan"
        neighbor.links = [distant.id]
        other.tags = root.tags
        let index = LibraryIndex(notes: [root, neighbor, distant, other])
        XCTAssertEqual(index.context(query: "today", taskID: root.taskID).map(\.id), [root.id, neighbor.id])
        XCTAssertTrue(index.context(query: "").isEmpty)
        XCTAssertTrue(index.context(query: "Private", noteID: UUID()).isEmpty)
        XCTAssertTrue(index.context(query: "", taskID: UUID(), noteID: root.id).isEmpty)
        XCTAssertTrue(index.context(query: "today", limit: 0).isEmpty)
        XCTAssertTrue(index.context(query: "today", characterLimit: 1).isEmpty)
        let scope = index.context(query: "today", noteID: root.id, characterLimit: 190)
        XCTAssertEqual(scope.count, 2)
        XCTAssertTrue(scope[0].excerpt.contains("today"))
        let lengths = scope.map { [$0.title, $0.reason, $0.excerpt, $0.origin, $0.sourceURL ?? ""].joined().count }
        XCTAssertLessThanOrEqual(lengths.reduce(0, +), 190)
        let many = (0..<60).map { Note(title: "Note \($0)", body: String(repeating: "X", count: 5000)) }
        let limited = LibraryIndex(notes: many).context(query: "Note", limit: 200, characterLimit: .max)
        XCTAssertEqual(limited.count, 16)
        XCTAssertLessThanOrEqual(limited.map(\.excerpt.count).reduce(0, +), 32_000)
    }

    func testEditDeleteAndTaskCreationAreTransactional() throws {
        let db = try database()
        var note = Note(title: "Launch", body: "Keep this text private")
        note.tags = ["planning"]
        note.sourceURL = "https://example.org/launch"
        try LibraryDocuments.save(note, replacing: nil, in: db)
        let stored = try XCTUnwrap(db.get(Note.self, id: note.id))
        XCTAssertThrowsError(try LibraryDocuments.save(note, replacing: nil, in: db))
        let task = try LibraryDocuments.createTask(for: stored, title: "  Review launch  ", in: db)
        XCTAssertEqual(task.title, "Review launch")
        XCTAssertEqual(task.tags, stored.tags)
        XCTAssertEqual(task.notes, stored.sourceURL)
        XCTAssertThrowsError(try LibraryDocuments.createTask(for: stored, title: "Extra task", in: db))
        XCTAssertThrowsError(try LibraryDocuments.save(note, replacing: stored, in: db))
        XCTAssertThrowsError(try LibraryDocuments.delete(stored, in: db))
        let refreshed = try XCTUnwrap(db.get(Note.self, id: stored.id))
        XCTAssertEqual(refreshed.taskID, task.id)
        var linked = Note(title: "Other note")
        linked.links = [note.id, note.id, linked.id, UUID()]
        try LibraryDocuments.save(linked, replacing: nil, in: db)
        XCTAssertEqual(try db.get(Note.self, id: linked.id)?.links, [note.id])
        try LibraryDocuments.delete(refreshed, in: db)
        XCTAssertEqual(try db.get(Note.self, id: linked.id)?.links, [])
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testMarkdownExportRoundTripAndDuplicateProtection() throws {
        let db = try database()
        let destination = try folder()
        var a = Note(title: "../../ 날짜: \"대표\" | 🧭", body: "\n# Heading\n---\n[[Follow up]]\n")
        let b = Note(title: "Follow up", body: "끝\n\n")
        a.sourceURL = "https://example.org/story?a=b"
        a.links = [b.id]
        a.tags = ["planning", "한국어"]
        a.taskID = UUID()
        let folder = try LibraryDocuments.export([a, b], to: destination)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        XCTAssertTrue(files.allSatisfy { $0.pathExtension == "md" })
        let imported = try LibraryDocuments.read(files)
        let copy = try XCTUnwrap(imported.first { $0.id == a.id })
        XCTAssertEqual(copy.title, a.title)
        XCTAssertEqual(copy.body, a.body)
        XCTAssertEqual(copy.sourceURL, a.sourceURL)
        XCTAssertEqual(copy.tags, a.tags)
        XCTAssertEqual(copy.taskID, a.taskID)
        XCTAssertEqual(copy.links, a.links)
        XCTAssertEqual(try LibraryDocuments.insert(imported, in: db).count, 2)
        XCTAssertEqual(try LibraryDocuments.insert(imported, in: db).count, 0)
        XCTAssertNil(try db.get(Note.self, id: a.id)?.taskID)
        XCTAssertEqual(try LibraryIndex(notes: db.all(Note.self)).linkedCount(for: b.id), 1)
    }

    func testPlainMarkdownAndMalformedImports() throws {
        let source = "# Summer\r\n\r\nTwo weeks"
        XCTAssertEqual(try LibraryDocuments.parse(source, filename: "vacation.md").title, "Summer")
        XCTAssertEqual(try LibraryDocuments.parse(source, filename: "vacation.md").body, source)
        XCTAssertEqual(try LibraryDocuments.parse("abc", filename: "vacation.md").title, "vacation")
        XCTAssertThrowsError(try LibraryDocuments.parse("a\0b", filename: "binary.md"))
        XCTAssertThrowsError(try LibraryDocuments.parse("---\ndaymark: 1\nid: x\n---\ntext", filename: "broken.md"))
        XCTAssertNil(LibraryDocuments.website("file:///Users/local"))
        XCTAssertNil(LibraryDocuments.website("https://name:secret@example.org"))
        XCTAssertNil(LibraryDocuments.website("https://"))
        XCTAssertNotNil(LibraryDocuments.website("https://example.org"))
        XCTAssertEqual(LibraryDocuments.tags("  #Design, design，#weekly review, # , Art"), ["Design", "weekly review", "Art"])
    }
}
