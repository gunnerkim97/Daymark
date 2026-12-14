import XCTest
import DaymarkCore

final class ReferenceTests: XCTestCase {
    private func database(_ notes: [Note] = []) throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("test.sqlite"))
        for note in notes { try db.save(note) }
        return db
    }

    func testAuditUsesRealSourceCoordinatesAndSkipsExamples() throws {
        let tick = "\u{60}"
        let fence = String(repeating: tick, count: 3)
        let code = "\(tick)[[Code]]\(tick) \\[[Escaped]] \(tick)\(tick)\(tick)[[Small]]\(tick)\(tick)\(tick)"
        let body = [
            "🙂 한글 1️⃣", "Compare [[  Coffee ]]와 [[COFFEE]]", code,
            fence + "swift", "[[Code]]", fence, "~~~", "[[Fenced]]", "~~~",
            "A [[출판]] date", "[[   ]] [[Broken", "After]] [[\(String(repeating: "A", count: 513))]]"
        ].joined(separator: "\r\n")
        let source = Note(title: "Shelf", body: body)
        let destination = Note(title: "coffee")
        let other = Note(title: "COFFEE")
        let notes = [source, destination, other, Note(title: "Code"), Note(title: "Escaped")]
        let index = LibraryIndex(notes: notes)
        XCTAssertEqual(index.linkedCount(for: source.id), 0)
        XCTAssertEqual(index.unresolvedCount(for: source.id), 2)
        let audit = ReferenceAudit(notes: notes + [source])
        XCTAssertEqual(audit.entries.count, 2)
        let row = try XCTUnwrap(audit.entry(source: source.id, title: "Coffee"))
        XCTAssertEqual(row.line, 2)
        XCTAssertEqual(row.range, (body as NSString).range(of: "[[  Coffee ]]"))
        XCTAssertEqual(row.state, .ambiguous)
        XCTAssertEqual(row.matches, 2)
        XCTAssertEqual(row.occurrences, 2)
        let context = ReferenceAudit.context(for: row, in: source)
        XCTAssertEqual(context.before, "Compare ")
        XCTAssertEqual(context.after, "와 [[COFFEE]]")
        var changed = source
        changed.body = "Changed"
        XCTAssertEqual(ReferenceAudit.context(for: row, in: changed).before, "")
        XCTAssertEqual(audit.filtered(state: .missing, query: "출").first?.line, 10)
        XCTAssertEqual(Set(audit.candidates(for: row, query: "", limit: 2).map(\.id)), [other.id, destination.id])
        XCTAssertEqual(audit.candidates(for: row, query: other.id.uuidString).map(\.id), [other.id])
        XCTAssertThrowsError(try audit.preview(source: source.id, title: "Escaped", target: other.id))
        XCTAssertThrowsError(try audit.preview(source: source.id, title: "coffee", target: source.id))
        XCTAssertThrowsError(try audit.preview(source: source.id, title: "출판", target: UUID()))
    }

    func testReaderAndGraphBothIgnoreEscapesLinksImagesAndCode() throws {
        let tick = "\u{60}"
        let sample = """
        \\[[Paper]] and [[Paper]] and \\[[Paper]]
        🐾 [Read [[Paper]]](https://example.org) and ![ [[Proof]] ](https://example.org/image.png)
        \(tick)[[Proof]]\(tick) and &#91;[Proof]] and [[**Proof**]]
        [See the article](https://example.org/[[Proof]]).
        """
        let spans = sample.split(separator: "\n").flatMap { ReadingSpan.parse(String($0)) }
        let linked: [String] = spans.compactMap {
            if case .note(let text) = $0.destination { return text }
            return nil
        }
        XCTAssertEqual(linked, ["Paper"])
        let source = Note(title: "Source", body: sample)
        let target = Note(title: "Paper")
        let notes = [source, target, Note(title: "Proof")]
        let audit = ReferenceAudit(notes: notes)
        XCTAssertEqual(audit.entries.count, 1)
        let row = try XCTUnwrap(audit.entries.first)
        XCTAssertEqual(row.occurrences, 1)
        XCTAssertEqual(row.range.location, "\\[[Paper]] and ".utf16.count)
        let graph = LibraryIndex(notes: notes)
        XCTAssertNil(graph.resolve(title: "Proof", from: source.id))
        XCTAssertEqual(graph.resolve(title: "Paper", from: source.id), target.id)
        XCTAssertEqual(graph.related(to: source.id).map(\.id), [target.id])
    }

    func testChosenLinkFollowsRenameAndNeverFallsBackAfterDeletion() throws {
        let source = Note(title: "Booklet", body: "Check [[Stock]] and [[ stock ]]")
        let copy = Note(title: "Print", body: "[[Stock]]")
        let first = Note(title: "Stock", body: "Uncoated sheet")
        let second = Note(title: "Stock", body: "Gloss")
        let db = try database([source, first, second, copy])
        let service = ReferenceService(database: db)
        let preview = try service.audit().preview(source: source.id, title: "Stock", target: first.id)
        let receipt = try service.apply(source: source.id, title: "STOCK", target: first.id, digest: preview.digest)
        XCTAssertEqual(receipt.saved.body.utf8.map { $0 }, source.body.utf8.map { $0 })
        XCTAssertEqual(receipt.saved.referenceChoices, ["stock": first.id])
        XCTAssertEqual(try service.audit().entry(source: copy.id, title: "stock")?.state, .ambiguous)
        var renamed = try XCTUnwrap(db.get(Note.self, id: first.id))
        renamed.title = "New paper"
        try db.save(renamed)
        let notes = try db.all(Note.self)
        let index = LibraryIndex(notes: notes)
        XCTAssertEqual(index.resolve(title: "Stock", from: source.id), first.id)
        XCTAssertEqual(index.resolve(title: "Stock", from: copy.id), second.id)
        XCTAssertEqual(index.related(to: first.id).first?.id, source.id)
        XCTAssertEqual(index.related(to: source.id).first?.kind, .reference)
        XCTAssertEqual(index.unresolvedCount(for: source.id), 0)
        let route = MemoryPathIndex(library: index)
        XCTAssertEqual(try route.route(from: source.id, to: first.id).hops, 1)
        XCTAssertEqual(try route.route(from: source.id, to: second.id).status, .disconnected)
        let graph = WorkspaceGraph(.init(notes: notes))
        XCTAssertEqual(graph.degree(of: .init(.note, source.id)), 1)
        let recall = try RecallSearch.find("Booklet", notes: notes, includeLinks: true)
        XCTAssertEqual(recall.linked.map(\.citation.noteID), [first.id])
        XCTAssertThrowsError(try service.undo(receipt))
        try LibraryDocuments.delete(renamed, in: db)
        let after = try service.audit()
        XCTAssertEqual(after.entry(source: source.id, title: "stock")?.state, .missing)
        XCTAssertNil(LibraryIndex(notes: after.notes).resolve(title: "Stock", from: source.id))
        let automatic = try after.preview(source: source.id, title: "Stock", target: nil)
        XCTAssertEqual(automatic.next?.id, second.id)
        XCTAssertEqual(automatic.state, .automatic)
        let changed = try service.apply(source: source.id, title: "Stock", target: nil, digest: automatic.digest)
        XCTAssertNil(changed.saved.referenceChoices)
        try service.undo(changed)
        XCTAssertEqual(try service.audit().entry(source: source.id, title: "Stock")?.state, .missing)
    }

    func testReviewRejectsStaleSourceTargetAndTitleRoster() throws {
        let source = Note(title: "Source", body: "Background [[Draft]]")
        let target = Note(title: "Draft", body: "Original")
        let db = try database([source, target])
        let writer = try Database(url: db.url)
        let service = ReferenceService(database: db)
        let snapshot = try service.audit().preview(source: source.id, title: "Draft", target: target.id)
        func save() throws -> ReferenceService.Receipt {
            try service.apply(source: source.id, title: "Draft", target: target.id, digest: snapshot.digest)
        }
        var item = try XCTUnwrap(writer.get(Note.self, id: source.id))
        item.body = "Amended [[Draft]]"
        try writer.save(item)
        XCTAssertThrowsError(try save())
        item.body = "Amended [[Something else]]"
        try writer.save(item)
        XCTAssertThrowsError(try save())
        try writer.save(source)
        var destination = target
        destination.body = "Changed"
        try writer.save(destination)
        XCTAssertThrowsError(try save())
        try writer.save(target)
        let duplicate = Note(title: "Draft")
        try writer.save(duplicate)
        XCTAssertThrowsError(try save())
        try writer.delete(Note.self, id: duplicate.id)
        let receipt = try save()
        XCTAssertThrowsError(try save())
        var changed = receipt.saved
        changed.tags = ["other work"]
        try writer.save(changed)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try db.get(Note.self, id: source.id)?.tags, ["other work"])
    }

    func testReviewPreservesExplicitLinksAndRoundTripsAcrossArchiveAndMarkdown() throws {
        let target = Note(title: "Paper")
        let linked = Note(title: "Photos")
        var source = Note(title: "Printed edition", body: "📗 [[Proof]]")
        source.links = [linked.id]
        let db = try database([source, target, linked])
        let service = ReferenceService(database: db)
        let preview = try service.audit().preview(source: source.id, title: "Proof", target: target.id)
        let receipt = try service.apply(source: source.id, title: "Proof", target: target.id, digest: preview.digest)
        XCTAssertEqual(receipt.saved.links, [linked.id])
        let markdown = try LibraryDocuments.markdown(receipt.saved)
        let loaded = try LibraryDocuments.parse(markdown, filename: "Proof.md")
        XCTAssertEqual(loaded.referenceChoices, ["proof": target.id])
        XCTAssertEqual(loaded.body, source.body)
        let stale = markdown.replacingOccurrences(of: "[[Proof]]", with: "[[Changed]]")
        XCTAssertThrowsError(try LibraryDocuments.parse(stale, filename: "Changed.md"))
        let copy = try database()
        let package = try ArchiveIO.export(.json, from: db)
        let plan = try ArchiveIO.preview(package, format: .json, in: copy)
        _ = try plan.merge()
        let restored = try XCTUnwrap(copy.get(Note.self, id: source.id))
        XCTAssertEqual(restored.referenceChoices, loaded.referenceChoices)
        XCTAssertEqual(restored.links, [linked.id])
        XCTAssertEqual(try ReferenceService(database: copy).audit().entry(source: source.id, title: "Proof")?.destination, target.id)
        var draft = restored
        draft.body = "Just an example \\[[Proof]]"
        try LibraryDocuments.save(draft, replacing: restored, in: copy)
        let pruned = try XCTUnwrap(copy.get(Note.self, id: source.id))
        XCTAssertNil(pruned.referenceChoices)
        XCTAssertEqual(pruned.links, [linked.id])
        draft = pruned
        draft.body = "[[Proof]]"
        try LibraryDocuments.save(draft, replacing: pruned, in: copy)
        XCTAssertEqual(try ReferenceService(database: copy).audit().entry(source: source.id, title: "Proof")?.state, .missing)
    }
}
