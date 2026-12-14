import XCTest
@testable import DaymarkCore

final class CanvasBoardTests: XCTestCase {
    private func workspace() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("board.sqlite"))
    }

    func testCanvasEditsKeepLinkedContentsLiveAcrossConnections() throws {
        let db = try workspace()
        let second = try Database(url: db.url)
        let service = CanvasService(database: db)
        var source = Note(title: "Title 1", body: "Private note text")
        let ref = WorkReference(.note, source.id)
        let card = CanvasBoard.Card(reference: ref, at: .origin)
        let board = CanvasBoard(title: "Ideas", cards: [card])
        XCTAssertThrowsError(try service.save(board, replacing: nil))
        try db.save(source)
        let saved = try service.save(board, replacing: nil)
        let raw = try Database.encoder().encode(saved)
        XCTAssertFalse(String(decoding: raw, as: UTF8.self).contains("Title 1"))
        XCTAssertFalse(String(decoding: raw, as: UTF8.self).contains("Private note text"))
        source.title = "Title 2"
        try second.save(source)
        XCTAssertEqual(try CanvasCatalog.record(for: ref, in: db)?.title, "Title 2")
        let reopened = try second.get(CanvasBoard.self, id: saved.id)
        XCTAssertEqual(reopened, saved)
        var first = saved
        try first.move(card.id, to: .init(512, -72))
        let changed = try service.commit(first, replacing: saved)
        var next = try XCTUnwrap(changed.after)
        XCTAssertEqual(try second.get(CanvasBoard.self, id: saved.id)?.cards[0].position, .init(512, -72))
        next.title = "Newer title"
        let other = CanvasService(database: second)
        XCTAssertThrowsError(try other.save(next, replacing: saved))
        let newest = try other.save(next, replacing: changed.after)
        XCTAssertThrowsError(try service.undo(changed))
        XCTAssertEqual(try db.get(CanvasBoard.self, id: saved.id), newest)
    }

    func testCanvasRemovingCardOnlyRemovesAttachedArrows() throws {
        let db = try workspace()
        let service = CanvasService(database: db)
        let task = WorkItem(title: "기록 확인")
        try db.save(task)
        let a = CanvasBoard.Card(reference: .init(.task, task.id), at: .origin)
        let b = CanvasBoard.Card(sticky: "Next", at: .init(320, 0))
        let c = CanvasBoard.Card(sticky: "Last", at: .init(640, 0))
        let shape = CanvasBoard(title: "Plan", cards: [a,b,c], arrows: [
            .init(from: a.id, to: b.id), .init(from: b.id, to: c.id), .init(from: c.id, to: a.id)])
        let start = try service.save(shape, replacing: nil)
        var changed = start
        changed.remove(a.id)
        XCTAssertEqual(changed.arrows, [start.arrows[1]])
        let receipt = try service.commit(changed, replacing: start)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id)?.title, task.title)
        try db.delete(WorkItem.self, id: task.id)
        try service.undo(receipt)
        let restored = try XCTUnwrap(db.get(CanvasBoard.self, id: start.id))
        XCTAssertNotEqual(restored.revision, start.revision)
        XCTAssertEqual(restored.cards, start.cards)
        XCTAssertEqual(restored.arrows, start.arrows)
        XCTAssertNil(try CanvasCatalog.record(for: .init(.task, task.id), in: db))
        XCTAssertThrowsError(try service.undo(receipt))
        let removed = try service.commit(nil, replacing: restored)
        XCTAssertNil(try db.get(CanvasBoard.self, id: start.id))
        try service.undo(removed)
        XCTAssertEqual(try db.get(CanvasBoard.self, id: start.id)?.cards, start.cards)
    }

    func testCanvasTidyIsStableForChainsLoopsAndIsolatedCards() throws {
        var board = CanvasBoard(title: "Flow")
        for index in 0..<CanvasBoard.maxCards {
            let card = CanvasBoard.Card(sticky: String(index), at: board.freePoint(near: .init(11997, 11999)))
            if let previous = board.cards.last, index < 80 {
                board.arrows.append(.init(from: previous.id, to: card.id))
            }
            board.cards.append(card)
        }
        board.arrows.append(.init(from: board.cards[79].id, to: board.cards[0].id))
        try board.validate()
        XCTAssertEqual(Set(board.cards.map(\.position)).count, board.cards.count)
        let arranged = board.arranged()
        try arranged.validate()
        XCTAssertEqual(arranged, arranged.arranged())
        XCTAssertEqual(Set(arranged.cards.map(\.position)).count, board.cards.count)
        XCTAssertEqual(arranged.arrows, board.arrows)
        XCTAssertEqual(arranged.cards.map(\.id), board.cards.map(\.id))
    }

    func testCanvasRejectsDuplicatesInvalidArrowsAndOutOfRangePositions() throws {
        let a = CanvasBoard.Card(sticky: "One", at: .origin)
        let b = CanvasBoard.Card(sticky: "Two", at: .init(320, 0))
        var board = CanvasBoard(title: "Header", cards: [a,b])
        board.arrows = [.init(from: a.id, to: a.id)]
        XCTAssertThrowsError(try board.validate())
        board.arrows = [.init(from: a.id, to: UUID())]
        XCTAssertThrowsError(try board.validate())
        board.arrows = [.init(from: a.id, to: b.id), .init(from: b.id, to: a.id)]
        XCTAssertThrowsError(try board.validate())
        board.arrows = [.init(from: a.id, to: b.id, label: "line\nbreak")]
        XCTAssertThrowsError(try board.validate())
        XCTAssertThrowsError(try board.move(a.id, to: .init(Int.max, 0)))
        board.arrows = []
        board.cards = [b,b]
        XCTAssertThrowsError(try board.validate())
        let id = UUID()
        board.cards = [.init(reference: .init(.note, id), at: .origin), .init(reference: .init(.note, id), at: .init(48,0))]
        XCTAssertThrowsError(try board.validate())
        board.cards = [.init(reference: .init(.run, UUID()), at: .origin)]
        XCTAssertThrowsError(try board.validate())
        board.cards = [.init(sticky: String(repeating: "a", count: 641), at: .origin)]
        XCTAssertThrowsError(try board.validate())
    }

    func testCanvasVersionsPreserveBoardAndExportRelatedCategories() throws {
        let db = try workspace()
        let note = Note(title: "Working title", body: "Private body")
        try db.save(note)
        let sticky = CanvasBoard.Card(sticky: "원래 아이디어", ink: .rose, at: .origin)
        let ref = CanvasBoard.Card(reference: .init(.note, note.id), at: .init(320, -72))
        var board = CanvasBoard(title: "Proof", cards: [sticky, ref],
                                arrows: [.init(from: sticky.id, to: ref.id, label: "Supports")])
        try board.remember("First")
        let version = try XCTUnwrap(board.versions.first)
        board.remove(ref.id)
        for i in 1..<CanvasBoard.maxVersions { try board.remember("Pass \(i + 1)") }
        XCTAssertThrowsError(try board.remember("Too many"))
        let saved = try CanvasService(database: db).save(board, replacing: nil)
        let export = try ArchiveIO.workspace(in: db)
        XCTAssertEqual(export.missingSections(in: [.canvases]), [.notes])
        let partial = try export.data(sections: [.canvases])
        XCTAssertFalse(String(decoding: partial, as: UTF8.self).contains("Private body"))
        let other = try workspace()
        try ArchiveIO.preview(partial, format: .json, in: other).merge()
        let reopened = try XCTUnwrap(other.get(CanvasBoard.self, id: board.id))
        XCTAssertEqual(reopened, saved)
        var restored = reopened
        try restored.restore(version.id)
        let changed = try CanvasService(database: other).save(restored, replacing: reopened)
        XCTAssertEqual(changed.cards, [sticky,ref])
        XCTAssertEqual(changed.arrows.first?.label, "Supports")
        let backup = db.url.deletingLastPathComponent().appendingPathComponent("backup.sqlite")
        _ = try BackupFiles.save(from: db, to: backup)
        let third = try workspace()
        try ArchiveIO.preview(Data(contentsOf: backup), format: .sqlite, in: third).merge()
        XCTAssertEqual(try third.get(CanvasBoard.self, id: board.id), saved)
        XCTAssertEqual(try third.get(Note.self, id: note.id)?.title, note.title)
    }

    func testCanvasProjectDraftIncludesOnlyOpenMatchingItemsAndSelectedSources() throws {
        let project = Project(name: "Studio")
        var work = WorkItem(title: "Proof")
        work.projectID = project.id
        var done = WorkItem(title: "Sent")
        done.projectID = project.id
        done.completedAt = Date()
        let excluded = WorkItem(title: "Elsewhere")
        var linked = Note(title: "Letter")
        linked.taskID = work.id
        let preferred = ResearchQuestion(title: "What changed?", taskID: work.id)
        let sample = CanvasProjectDraft(project: project, work: [work, done, excluded], notes: [linked], questions: [preferred])
        let board = sample.make(title: "Overview")
        XCTAssertEqual(board.cards.compactMap(\.reference), [.init(.project, project.id), .init(.task, work.id),
                                                             .init(.question, preferred.id)])
        XCTAssertEqual(board.arrows.count, 2)
        try board.validate()
        let catalog = CanvasCatalog(cards: board.cards, tasks: [], projects: [project], notes: [], questions: [preferred])
        XCTAssertNil(catalog.records[.init(.task, work.id)])
        XCTAssertEqual(catalog.records[.init(.project, project.id)]?.title, project.name)
    }
}
