import XCTest
@testable import DaymarkCore

final class ProposalLinkTests: XCTestCase {
    func testUndoProtectsLaterPeopleAndCanvasLinksAcrossConnections() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("Links.sqlite"))
        let other = try Database(url: db.url)
        let service = ProposalService(database: db)
        let draft = try service.submit(ProposalDraft(id: UUID(), title: "Field trip", author: "Assistant",
            reason: "Prepare a route.", changes: [
                .init("trip", .createProject("Field trip")),
                .init("map", .createTask(.init(title: "Prepare a route", project: "trip")))
            ]))
        try service.apply(service.review(draft.id), selected: ["trip", "map"])
        let approved = try service.review(draft.id)
        let task = draft.rows[1].recordID, project = draft.rows[0].recordID
        var person = PersonRecord(name: "Designer")
        person.taskIDs = [task]
        _ = try PeopleService(database: other).save(person, replacing: nil)
        XCTAssertThrowsError(try service.undo(approved))
        XCTAssertNotNil(try db.get(Project.self, id: project))
        XCTAssertNotNil(try db.get(WorkItem.self, id: task))
        try other.delete(PersonRecord.self, id: person.id)
        for ref in [WorkReference(.project, project), WorkReference(.task, task)] {
            let card = CanvasBoard.Card(reference: ref, at: .origin)
            let board = CanvasBoard(title: "Walking map", cards: [card])
            _ = try CanvasService(database: other).save(board, replacing: nil)
            XCTAssertThrowsError(try service.undo(approved))
            XCTAssertNotNil(try db.get(Project.self, id: project))
            XCTAssertNotNil(try db.get(WorkItem.self, id: task))
            try other.delete(CanvasBoard.self, id: board.id)
        }
        try service.undo(approved)
        XCTAssertNil(try other.get(Project.self, id: project))
        XCTAssertNil(try other.get(WorkItem.self, id: task))
    }
}
