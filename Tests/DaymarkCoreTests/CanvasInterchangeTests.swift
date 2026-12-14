import XCTest
@testable import DaymarkCore

final class CanvasInterchangeTests: XCTestCase {
    func testCanvasSnapshotRedactsRecordIDsByDefaultAndKeepsGeometryAndColor() throws {
        let note = Note(title: "Interview transcript", body: "Personal details")
        let ref = WorkReference(.note, note.id)
        let attached = CanvasBoard.Card(reference: ref, at: .init(-345, 178))
        var board = CanvasBoard(title: "Private working name", cards: [attached])
        for (offset, ink) in CanvasBoard.Ink.allCases.enumerated() {
            let card = CanvasBoard.Card(sticky: "기록 \(offset)\nSecond line", ink: ink, at: .init(344 * offset, -137))
            board.cards.append(card)
            board.arrows.append(.init(from: attached.id, to: card.id, label: "Discuss"))
        }
        try board.remember("Internal milestone")
        let data = try CanvasInterchange.snapshot(board)
        let text = String(decoding: data, as: UTF8.self)
        for privateValue in [board.title, board.id.uuidString, note.id.uuidString, attached.id.uuidString, note.title, note.body, "Internal milestone"] {
            XCTAssertFalse(text.contains(privateValue))
        }
        let copy = try CanvasInterchange.review(data, named: "Another board")
        XCTAssertNotEqual(copy.board.id, board.id)
        XCTAssertEqual(copy.board.cards[0].text, "Note")
        XCTAssertTrue(copy.board.references.isEmpty)
        XCTAssertTrue(copy.board.versions.isEmpty)
        XCTAssertEqual(copy.board.cards.map(\.position), board.cards.map(\.position))
        XCTAssertEqual(copy.board.cards.dropFirst().map(\.ink), CanvasBoard.Ink.allCases)
        XCTAssertEqual(copy.board.arrows.map(\.label), board.arrows.map(\.label))
        XCTAssertEqual(copy.board.arrows.map(\.to), copy.board.cards.dropFirst().map(\.id))
        XCTAssertFalse(copy.repositioned)
        let titled = try CanvasInterchange.snapshot(board, titles: [ref: note.title])
        XCTAssertEqual(try CanvasInterchange.review(titled, named: "Copy").board.cards[0].text, note.title)
        XCTAssertFalse(String(decoding: titled, as: UTF8.self).contains(note.body))
    }

    func testCanvasImportKeepsURLAndFileReferencesInertAndExplainsLineChanges() throws {
        let data = Data(#"""
        {
          "nodes": [
            {"id":"a","type":"file","file":"../../private.txt","x":-90000,"y":0,"width":210,"height":240},
            {"id":"b","type":"link","url":"https://example.invalid/","x":90000,"y":0,"width":210,"height":240},
            {"id":"c","type":"group","label":"Questions","x":0,"y":100,"width":500,"height":1020,"background":"cover.png"}
          ],
          "edges": [
            {"id":"ab","fromNode":"a","toNode":"b","fromEnd":"arrow","toEnd":"none","label":"See"},
            {"id":"bc","fromNode":"b","toNode":"c","toEnd":"none"}
          ]
        }
        """#.utf8)
        let review = try CanvasInterchange.review(data, named: "Inert")
        XCTAssertEqual(review.externalCards, 2)
        XCTAssertEqual(review.groups, 1)
        XCTAssertEqual(review.simplifiedArrows, 1)
        XCTAssertTrue(review.repositioned)
        XCTAssertTrue(review.board.cards.allSatisfy { $0.reference == nil && $0.position.valid })
        XCTAssertEqual(review.board.cards.map(\.text), ["../../private.txt", "https://example.invalid/", "Questions"])
        XCTAssertEqual(review.board.arrows.first?.from, review.board.cards[1].id)
        XCTAssertEqual(review.board.arrows.first?.to, review.board.cards[0].id)
    }

    func testCanvasImportRejectsAmbiguousOversizedOrInvalidData() throws {
        let node = #"{"id":"id","type":"text","text":"One","x":0,"y":0,"width":120,"height":100}"#
        let line = #"{"id":"line","fromNode":"id","toNode":"missing"}"#
        let huge = node.replacingOccurrences(of: #""x":0"#, with: #""x":9223372036854775807"#)
        let long = node.replacingOccurrences(of: "One", with: String(repeating: "가", count: 641))
        let cases = ["{}", #"{"nodes":[]}"#, "{\"nodes\":[\(node),\(node)]}", "{\"nodes\":[\(huge)]}",
                     "{\"nodes\":[\(node)],\"edges\":[\(line)]}", "{\"nodes\":[\(long)]}"]
        for source in cases {
            XCTAssertThrowsError(try CanvasInterchange.review(Data(source.utf8), named: "Rejected"))
        }
        XCTAssertThrowsError(try CanvasInterchange.review(Data(count: CanvasInterchange.maxBytes + 1), named: "Too big"))
        XCTAssertThrowsError(try CanvasInterchange.read(XCTUnwrap(URL(string: "https://example.invalid/a.canvas"))))
    }

    func testCanvasExchangeCreatesIndependentBoardAndProtectsLiveDatabase() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("work.sqlite"))
        let service = CanvasService(database: db)
        let board = try service.save(CanvasBoard(title: "Original", cards: [.init(sticky: "An idea", at: .origin)]), replacing: nil)
        let target = root.appendingPathComponent("Import.canvas")
        XCTAssertThrowsError(try CanvasInterchange.export(board, to: db.url, separateFrom: db.url))
        try CanvasInterchange.export(board, to: target, separateFrom: db.url)
        let alias = root.appendingPathComponent("Alias.canvas")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        XCTAssertThrowsError(try CanvasInterchange.read(alias))
        let review = try CanvasInterchange.read(target)
        XCTAssertEqual(review.board.title, "Import")
        let saved = try service.save(review.board, replacing: nil)
        XCTAssertNotEqual(saved.id, board.id)
        XCTAssertEqual(try db.get(CanvasBoard.self, id: board.id), board)
        XCTAssertEqual(try db.all(CanvasBoard.self).count, 2)
    }
}
