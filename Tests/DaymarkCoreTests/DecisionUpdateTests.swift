import XCTest
@testable import DaymarkCore

private struct AudiencePreferences: Record {
    static let kind = "preferences"
    var id = UUID()
    var disabled: [String]
}

final class DecisionUpdateTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    private func date(_ index: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: index, to: start)!
    }

    private func topic() throws -> (DecisionUpdateService, DecisionService.Receipt) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("Update.sqlite"))
        let service = DecisionUpdateService(database: database)
        return (service, try decide(service, "Meet at the west gate", day: 0))
    }
    private func decide(_ service: DecisionUpdateService, _ title: String, previous: Note? = nil,
                        day: Int, retired: Bool = false) throws -> DecisionService.Receipt {
        let decisions = DecisionService(database: service.db)
        var draft = DecisionDraft(replacing: previous)
        draft.topic = "Cleanup"
        draft.title = title
        draft.rationale = "PRIVATE_RATIONALE"
        draft.retired = retired
        return try decisions.apply(decisions.preview(draft), now: date(day))
    }

    @discardableResult
    private func add(_ service: DecisionUpdateService, _ name: String, _ topic: UUID) throws -> UUID {
        _ = try service.apply(.include(name), to: service.board(topic))
        return try XCTUnwrap(service.board(topic).rows.last?.id)
    }

    @discardableResult
    private func tell(_ service: DecisionUpdateService, _ participant: UUID, _ note: Note, _ day: Int,
                      _ state: DecisionAudience.State? = .told, _ reason: String = "") throws -> DecisionUpdateService.Receipt {
        let current = try service.board(XCTUnwrap(note.decision?.seriesID))
        return try service.apply(.record(member: participant, version: note.id, state: state, day: date(day), reason: reason), to: current)
    }

    func testTwoLocationsAndThreeParticipants() throws {
        let (service, initial) = try topic()
        let id = initial.note.id
        let seo = try add(service, "Seo", id)
        let nari = try add(service, "Nari", id)
        try tell(service, seo, initial.note, 1)
        try tell(service, nari, initial.note, 1, .acknowledged)
        let east = try decide(service, "Meet at the east gate", previous: initial.note, day: 2)
        let chan = try add(service, "Chan", id)
        try tell(service, nari, east.note, 3)
        try tell(service, chan, east.note, 3, .acknowledged)
        let board = try service.board(id)
        XCTAssertEqual(board.pending.map(\.id), [seo])
        XCTAssertEqual(board.waiting.map(\.id), [nari])
        XCTAssertEqual(board.row(chan)?.need, .acknowledged)
        XCTAssertNil(board.correction(for: nari))
        let correction = try service.correction(board, member: seo)
        for place in ["east gate", "west gate"] { XCTAssertTrue(correction.contains(place)) }
        for secret in ["Seo", "Nari", "Chan", "PRIVATE", "Cleanup"] { XCTAssertFalse(correction.contains(secret)) }
        let reopened = DecisionUpdateService(database: try Database(url: service.db.url))
        XCTAssertEqual(try reopened.board(id), board)
        let receipt = try tell(reopened, seo, east.note, 4)
        XCTAssertTrue(try service.board(id).pending.isEmpty)
        try service.undo(receipt)
        XCTAssertEqual(try service.board(id).pending.map(\.id), [seo])
    }

    func testReaffirmedThenChangedUsesLastToldAndDoesNotInferDelivery() throws {
        let (service, initial) = try topic()
        let id = initial.note.id
        let member = try add(service, "안내", id)
        XCTAssertThrowsError(try tell(service, member, initial.note, 0, .unnecessary, "no change"))
        try tell(service, member, initial.note, 0)
        let second = try decide(service, "West gate with wet-weather shelter", previous: initial.note, day: 1)
        XCTAssertThrowsError(try tell(service, member, second.note, 2, .unnecessary))
        try tell(service, member, second.note, 2, .unnecessary, "Already accounted for in their plans")
        XCTAssertEqual(try service.board(id).row(member)?.need, .unnecessary)
        XCTAssertThrowsError(try tell(service, member, initial.note, 0, nil))
        let third = try decide(service, "North entrance", previous: second.note, day: 3)
        let board = try service.board(id)
        let text = try service.correction(board, member: member)
        XCTAssertTrue(text.contains(initial.note.title))
        XCTAssertTrue(text.contains(third.note.title))
        XCTAssertFalse(text.contains(second.note.title))
        XCTAssertEqual(try service.board(id).pending.count, 1)
    }

    func testDatesAndUndoStayConsistent() throws {
        let (service, first) = try topic()
        let member = try add(service, "Guide", first.note.id)
        XCTAssertThrowsError(try tell(service, member, first.note, -1))
        let next = try decide(service, "East gate", previous: first.note, day: 2)
        let saved = try tell(service, member, next.note, 2)
        XCTAssertThrowsError(try tell(service, member, first.note, 3))
        try tell(service, member, first.note, 1)
        XCTAssertThrowsError(try service.undo(saved))
        XCTAssertThrowsError(try DecisionService(database: service.db).undo(next))
        let view = try service.board(first.note.id)
        XCTAssertThrowsError(try service.apply(.record(member: member, version: next.note.id, state: .told,
                                                        day: date(10), reason: ""), to: view, now: date(9)))
        XCTAssertThrowsError(try service.apply(.include("guide"), to: view))
        XCTAssertThrowsError(try service.apply(.include("abc\u{202e}def"), to: view))
    }

    func testChangedSourcesAndBranchingNeverShowTheWrongWords() throws {
        let (service, first) = try topic()
        let id = first.note.id
        let member = try add(service, "Guide", id)
        try tell(service, member, first.note, 1)
        let next = try decide(service, "East gate", previous: first.note, day: 2)
        let expected = try service.board(id)
        var duplicate = next.note
        duplicate.id = UUID()
        try service.db.save(duplicate)
        XCTAssertNotNil(try service.board(id).problem)
        XCTAssertThrowsError(try service.correction(expected, member: member))
        try service.db.delete(Note.self, id: duplicate.id)
        var previous = try XCTUnwrap(service.db.get(Note.self, id: id))
        previous.title = "Different source text"
        try service.db.save(previous)
        XCTAssertNotNil(try service.board(id).problem)
        XCTAssertThrowsError(try service.correction(expected, member: member))
        try service.db.delete(Note.self, id: id)
        XCTAssertNotNil(try service.board(id).problem)
        try service.db.delete(Note.self, id: next.note.id)
        let orphan = try service.board(id)
        XCTAssertTrue(orphan.rows.isEmpty && orphan.tracked)
        _ = try service.apply(.clear, to: orphan)
        XCTAssertNil(try service.db.get(DecisionAudience.self, id: id))
    }

    func testRetireAndReopen() throws {
        let (service, first) = try topic()
        let member = try add(service, "Nari", first.note.id)
        try tell(service, member, first.note, 0)
        let previous = try service.board(first.note.id)
        let retired = try decide(service, "End the rota", previous: first.note, day: 2, retired: true)
        XCTAssertNotNil(try service.board(first.note.id).problem)
        XCTAssertThrowsError(try service.apply(.include("Chan"), to: previous))
        _ = try decide(service, "Resume at the east gate", previous: retired.note, day: 3)
        XCTAssertEqual(try service.board(first.note.id).pending.map(\.id), [member])
    }

    func testSameNamePeopleAndRevocation() throws {
        let (service, initial) = try topic()
        let id = initial.note.id
        let alice = PersonRecord(name: "하늘", role: "Team A", context: "PRIVATE_A")
        let bob = PersonRecord(name: "하늘", role: "Team B", context: "PRIVATE_B")
        for contact in [alice,bob] {
            try service.db.save(contact)
            _ = try service.apply(.link(UpdateContact(contact)), to: service.board(id))
        }
        let board = try service.board(id)
        XCTAssertEqual(board.rows.map(\.role), ["Team A", "Team B"])
        XCTAssertNotEqual(board.rows[0].id, board.rows[1].id)
        XCTAssertThrowsError(try service.apply(.link(UpdateContact(alice)), to: board))
        XCTAssertThrowsError(try service.sharedCounts())
        try tell(service, board.rows[1].id, initial.note, 0)
        _ = try service.apply(.shareCounts(true), to: service.board(id))
        let counts = try service.sharedCounts()
        XCTAssertEqual(counts.awaitingReply, 1)
        XCTAssertEqual(counts.notYetTold, 1)
        let stored = String(decoding: try Database.encoder().encode(service.db.all(DecisionAudience.self)), as: UTF8.self)
        for text in ["하늘", "Team A", "Team B", "gate", "PRIVATE"] { XCTAssertFalse(stored.contains(text)) }
        let prior = try service.board(id)
        var prefs = AudiencePreferences(disabled: ["people"])
        try service.db.save(prefs)
        XCTAssertTrue(try service.board(id).rows.isEmpty)
        XCTAssertThrowsError(try service.correction(prior, member: board.rows[0].id))
        XCTAssertEqual(try service.sharedCounts().notYetTold, 0)
        prefs.disabled = ["updates"]
        try service.db.save(prefs)
        XCTAssertThrowsError(try service.board(id))
        XCTAssertThrowsError(try service.sharedCounts())
        prefs.disabled = ["library"]
        try service.db.save(prefs)
        XCTAssertThrowsError(try service.board(id))
    }
}
