import XCTest
@testable import DaymarkCore

final class RehearsalTests: XCTestCase {
    private let day = TaskCapture.date("2026-03-08")!
    private func at(_ delta: Int) -> Date { Planner().addingDays(delta, to: day) }

    private func store() throws -> Database {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return try Database(url: path.appendingPathComponent("rehearsal.sqlite"))
    }

    private func prompt(_ index: Int = 0) throws -> RehearsalPrompt {
        try RehearsalPrompt(deck: "한국어", question: "Question \(index)", answer: "Answer \(index)")
    }

    private func passage(_ note: Note, _ phrase: String) throws -> RehearsalPassage {
        try RehearsalPassage(note, range: (note.body as NSString).range(of: phrase))
    }

    private func index(_ db: Database, now: Date? = nil) throws -> RehearsalIndex {
        try RehearsalIndex(cards: db.all(RehearsalCard.self), notes: db.all(Note.self), now: now ?? day)
    }

    func testHighlightPreservesWholeEmojiAndDecomposedKoreanAtExactOccurrence() throws {
        let phrase = "연필 👩🏽‍🎨 한"
        let note = Note(title: "Source", body: "First \(phrase)\r\n   \(phrase)\nlast")
        let mark = try ResearchHighlight(source: note, range: (note.body as NSString).range(of: "   \(phrase)\nlast"))
        let quote = try RehearsalPassage(mark, in: note)
        XCTAssertEqual(quote.quote, phrase + "\nlast")
        XCTAssertEqual(quote.range.location, mark.location + 3)
        XCTAssertEqual(quote.line, 2)
        XCTAssertTrue(quote.matches(note))
        let hidden = "👩🏽‍🎨 한"
        let range = (quote.quote as NSString).range(of: hidden)
        let card = try RehearsalPrompt(deck: "Korean", passage: quote, blank: range)
        XCTAssertTrue(card.answer.utf8.elementsEqual(hidden.utf8))
        XCTAssertEqual(card.front, "연필 _____\nlast")
        for bad in [NSRange(location: range.location, length: 1), NSRange(location: range.location, length: 2),
                    NSRange(location: range.location + range.length - 1, length: 1),
                    NSRange(location: Int.max, length: 1), NSRange(location: 0, length: Int.max)] {
            XCTAssertThrowsError(try RehearsalPrompt(deck: "Korean", passage: quote, blank: bad))
            XCTAssertThrowsError(try RehearsalPassage(note, range: NSRange(location: Int.max, length: bad.length)))
        }
        var moved = note
        moved.body = "New heading\n" + note.body
        XCTAssertThrowsError(try RehearsalPassage(mark, in: moved))
        XCTAssertEqual(quote.relocated(in: moved)?.line, 3)
        XCTAssertNil(try passage(note, phrase).relocated(in: moved))
    }

    func testQuestionsRequireEnoughContextAndCannotExposeHiddenPhrase() throws {
        let note = Note(title: "Blue sky", body: "Find blue under the BLUE sky")
        let source = try passage(note, note.body)
        XCTAssertThrowsError(try RehearsalPrompt(deck: "Ink", passage: source, blank: (note.body as NSString).range(of: "blue")))
        XCTAssertThrowsError(try RehearsalPrompt(deck: "Ink", passage: source, blank: source.range.nsRange))
        XCTAssertThrowsError(try RehearsalPrompt(deck: "  ", question: "What?", answer: "Only this"))
        XCTAssertThrowsError(try RehearsalPrompt(deck: "Ink", question: "What?", answer: " "))
        XCTAssertThrowsError(try RehearsalPrompt(deck: String(repeating: "X", count: 65), question: "?", answer: "Yes"))
        let title = try RehearsalPassage(note, field: .title, range: NSRange(location: 0, length: 8))
        XCTAssertTrue(title.matches(note))
        XCTAssertEqual(title.position, "Title")
    }

    func testFrozenSessionAcrossMidnightOnlyRetriesOnceAfterTwoInterveningTurnsAndUndoRestoresSchedule() throws {
        let db = try store()
        let service = RehearsalService(database: db)
        for number in 1...4 {
            try service.save(prompt(number), now: day.addingTimeInterval(Double(number)))
        }
        let rows = try index(db).cards(.due)
        var session = RehearsalSession(rows + rows, limit: 3)
        XCTAssertEqual(session.remaining, 3)
        let original = try XCTUnwrap(session.current)
        let beforeMidnight = at(1).addingTimeInterval(-2)
        let afterMidnight = at(1).addingTimeInterval(2.98)
        let miss = original.card.plan(.again, now: beforeMidnight)
        try session.rate(miss, turn: original, using: service, now: beforeMidnight)
        XCTAssertEqual(session.remaining, 3)
        XCTAssertEqual(session.current?.card.id, rows[1].id)
        XCTAssertThrowsError(try session.rate(miss, turn: original, using: service, now: beforeMidnight))
        let second = try XCTUnwrap(session.current)
        let expired = second.card.plan(.easy, now: beforeMidnight)
        XCTAssertThrowsError(try session.rate(expired, turn: second, using: service, now: afterMidnight))
        XCTAssertEqual(session.current?.id, second.id)
        for i in 1...2 {
            let turn = try XCTUnwrap(session.current)
            XCTAssertEqual(turn.card.id, rows[i].id)
            let next = turn.card.plan(.good, now: afterMidnight)
            try session.rate(next, turn: turn, using: service, now: afterMidnight)
        }
        let retry = try XCTUnwrap(session.current)
        XCTAssertEqual(retry.card.id, original.card.id)
        XCTAssertTrue(retry.retry)
        XCTAssertFalse(session.canRetry)
        let correct = retry.card.plan(.easy, retry: true, now: afterMidnight)
        XCTAssertEqual(correct.due, at(2))
        try session.rate(correct, turn: retry, using: service, now: afterMidnight)
        XCTAssertNil(session.current)
        XCTAssertEqual(session.reviewed, 3)
        XCTAssertEqual(session.missed.count, 1)
        XCTAssertEqual(try index(db, now: afterMidnight).cards(.due).map(\.id), [rows[3].id])
        try session.undo(using: service)
        XCTAssertEqual(session.current?.card.id, original.card.id)
        XCTAssertEqual(try db.get(RehearsalCard.self, id: original.card.id)?.due, at(1))
        for _ in 0..<3 { try session.undo(using: service) }
        XCTAssertFalse(session.canUndo)
        XCTAssertEqual(session.remaining, 3)
        XCTAssertEqual(try db.get(RehearsalCard.self, id: original.card.id), original.card)
    }

    func testScheduleUsesCivilDaysAndReviewInstantsAcrossTimeZones() throws {
        let db = try store()
        let service = RehearsalService(database: db)
        let initial = try XCTUnwrap(service.save(prompt(), now: day).after)
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-08T13:30:00Z"))
        for name in ["Asia/Seoul", "America/New_York"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: name))
            let tomorrow = initial.plan(.good, now: instant, calendar: calendar)
            XCTAssertEqual(AgentUsageReport.dayKey(tomorrow.due, calendar: calendar), "2026-03-09")
        }
        var expected = day
        for interval in [1, 3, 7, 14, 30, 30] {
            let list = try index(db, now: expected)
            var session = RehearsalSession(list.rows)
            let turn = try XCTUnwrap(session.current)
            let now = expected.addingTimeInterval(305)
            let plan = turn.card.plan(.good, now: now)
            expected = Planner().addingDays(interval, to: expected)
            try session.rate(plan, turn: turn, using: service, now: now)
            let reopened = try Database(url: db.url)
            let card = try XCTUnwrap(reopened.get(RehearsalCard.self, id: initial.id))
            XCTAssertEqual(card.due, expected)
            XCTAssertEqual(card.reviews.last?.at, now)
            try card.validate()
            let output = String(decoding: try Database.encoder().encode(card), as: UTF8.self)
            XCTAssertTrue(output.contains("\"due\":\"\(AgentUsageReport.dayKey(expected))\""))
            XCTAssertTrue(output.contains(ISO8601DateFormatter().string(from: now)))
        }
        let card = try XCTUnwrap(db.get(RehearsalCard.self, id: initial.id))
        XCTAssertEqual(card.plan(.again, now: expected).due, Planner().addingDays(1, to: expected))
    }

    func testSourceRepairProposalApprovalAndConcurrentChangesAreCheckedAtCommit() throws {
        let db = try store()
        let other = try Database(url: db.url)
        let service = RehearsalService(database: db)
        var note = Note(title: "Private explanation", body: "The answer is hidden.")
        try db.save(note)
        let source = try passage(note, note.body)
        let prompt = try RehearsalPrompt(deck: "Proof", passage: source, blank: (note.body as NSString).range(of: "hidden"))
        XCTAssertThrowsError(try service.propose(RehearsalPrompt(deck: "Proof", question: "Why?", answer: "Guess", passage: source)))
        let pending = try service.propose(prompt, now: day)
        XCTAssertEqual(try service.propose(prompt).id, pending.id)
        XCTAssertTrue(try index(db).cards(.due).isEmpty)
        XCTAssertEqual(try index(db).cards(.proposals).count, 1)
        XCTAssertTrue(try index(db).cards(.all, query: "hidden").isEmpty)
        XCTAssertTrue(try index(db).cards(.all, query: "Private explanation").isEmpty)
        XCTAssertThrowsError(try service.save(self.prompt(), replacing: pending))
        let approved = try service.save(prompt, replacing: pending, now: day)
        var session = RehearsalSession(try index(db).rows)
        let turn = try XCTUnwrap(session.current)
        note.title = "Changed title"
        try other.save(note)
        XCTAssertEqual(try index(db).cards(.checkSource).first?.source, .changed)
        XCTAssertThrowsError(try session.rate(turn.card.plan(.good, now: day), turn: turn, using: service, now: day))
        XCTAssertEqual(session.remaining, 1)
        XCTAssertThrowsError(try service.save(prompt, replacing: turn.card))
        let fresh = try XCTUnwrap(source.relocated(in: note))
        let adjusted = try RehearsalPrompt(deck: "Proof", passage: fresh, blank: XCTUnwrap(prompt.blank).nsRange)
        let changed = try service.save(adjusted, replacing: turn.card, now: day)
        XCTAssertEqual(try index(db).cards(.due).count, 1)
        XCTAssertThrowsError(try service.undo(approved))
        let paused = try service.setPaused(true, for: XCTUnwrap(changed.after))
        XCTAssertEqual(try index(db).cards(.paused).count, 1)
        try other.delete(Note.self, id: note.id)
        XCTAssertEqual(try index(db).cards(.checkSource).first?.source, .missing)
        try service.undo(paused)
        let saved = try service.save(self.prompt(), replacing: XCTUnwrap(changed.after))
        XCTAssertEqual(try index(db).cards(.due).first?.source, .standalone)
        let deleted = try service.remove(XCTUnwrap(saved.after))
        XCTAssertTrue(try index(db).rows.isEmpty)
        try service.undo(deleted)
        XCTAssertEqual(try index(db).rows.first?.card, saved.after)
        XCTAssertThrowsError(try service.undo(deleted))
    }

    func testStudyLogGroupsRatingsByRecordedDayIncludingZeroAndRetries() throws {
        let db = try store()
        let service = RehearsalService(database: db)
        for number in 0..<3 {
            try service.save(prompt(number), now: day.addingTimeInterval(Double(number)))
        }
        var session = RehearsalSession(try index(db).rows)
        for rating: RehearsalCard.Rating in [.again, .good, .easy, .good] {
            let turn = try XCTUnwrap(session.current)
            let now = at(1).addingTimeInterval(Double(session.ratings))
            try session.rate(turn.card.plan(rating, retry: turn.retry, now: now), turn: turn, using: service, now: now)
        }
        let cards = try db.all(RehearsalCard.self)
        let log = RehearsalLog(cards: cards, ending: at(6))
        XCTAssertEqual(log.days.map(\.date), (0...6).map(at))
        XCTAssertEqual(log.days.map { $0.entries.count }, [0, 4, 0, 0, 0, 0, 0])
        XCTAssertEqual(log.days[1].ratings(.good).count, 2)
        XCTAssertEqual(log.days[1].entries.first?.review.retry, true)
        XCTAssertEqual(log.days[1].entries.first?.card.id, log.days[1].ratings(.again).first?.card.id)
        let empty = RehearsalLog(cards: cards, ending: at(1), deck: "Other")
        XCTAssertEqual(empty.days.last?.entries.count, 0)
    }

    func testRatingUndoRejectsAnEditFromAnotherConnection() throws {
        let db = try store()
        let service = RehearsalService(database: db)
        try service.save(prompt(), now: day)
        var session = RehearsalSession(try index(db).rows)
        let turn = try XCTUnwrap(session.current)
        try session.rate(turn.card.plan(.again, now: day), turn: turn, using: service, now: day)
        XCTAssertNil(session.current)
        let saved = try XCTUnwrap(db.get(RehearsalCard.self, id: turn.card.id))
        let other = try Database(url: db.url)
        try RehearsalService(database: other).save(prompt(27), replacing: saved)
        XCTAssertThrowsError(try session.undo(using: service))
        XCTAssertEqual(try db.get(RehearsalCard.self, id: turn.card.id)?.prompt.front, "Question 27")
        XCTAssertEqual(session.ratings, 1)
    }

    func testPortableArchiveAndBackupPreserveHistoryReportDependenciesAndRejectForgedBlanks() throws {
        let db = try store()
        let service = RehearsalService(database: db)
        let note = Note(title: "원고", body: "Choose 원고 for the title")
        try db.save(note)
        let source = try passage(note, note.body)
        let card = try RehearsalPrompt(deck: "Source", passage: source, blank: (source.quote as NSString).range(of: "원고"))
        try service.save(card, now: day)
        var session = RehearsalSession(try index(db).rows)
        let turn = try XCTUnwrap(session.current)
        try session.rate(turn.card.plan(.easy, now: day), turn: turn, using: service, now: day)
        let exported = try ArchiveIO.workspace(in: db)
        XCTAssertEqual(exported.counts[.rehearsal], 1)
        XCTAssertEqual(exported.missingSections(in: [.rehearsal]), [.notes])
        let target = try store()
        let copy = try exported.data(sections: [.rehearsal])
        try ArchiveIO.preview(copy, format: .json, in: target).merge()
        XCTAssertEqual(try index(target).cards(.checkSource).count, 1)
        let full = try exported.data()
        try ArchiveIO.preview(full, format: .json, in: target).merge()
        XCTAssertEqual(try index(target).cards(.upcoming).first?.card, try db.get(RehearsalCard.self, id: turn.card.id))
        XCTAssertEqual(try ArchiveIO.preview(full, format: .json, in: target).additions, 0)
        let backup = db.url.deletingLastPathComponent().appendingPathComponent("Saved.sqlite")
        try db.backup(to: backup)
        let restored = try store()
        try ArchiveIO.preview(file: backup, format: .sqlite, in: restored).merge()
        XCTAssertEqual(try index(restored).cards(.upcoming).first?.card.reviews.count, 1)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: full) as? [String: Any])
        var cards = try XCTUnwrap(json["rehearsal"] as? [[String: Any]])
        var contents = try XCTUnwrap(cards[0]["prompt"] as? [String: Any])
        contents["answer"] = "other"
        cards[0]["prompt"] = contents
        json["rehearsal"] = cards
        XCTAssertThrowsError(try ArchiveIO.preview(JSONSerialization.data(withJSONObject: json), format: .json, in: target))
        json.removeValue(forKey: "rehearsal")
        XCTAssertEqual(try ArchiveIO.preview(JSONSerialization.data(withJSONObject: json), format: .json, in: target).additions, 0)
    }
}
