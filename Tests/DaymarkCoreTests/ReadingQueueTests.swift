import XCTest
@testable import DaymarkCore

final class ReadingQueueTests: XCTestCase {
    private let one = "https://example.org/essay?utm_source=field#intro"
    private let station = "https://example.org/feed.xml"
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("queue.sqlite"))
    }

    @discardableResult
    private func add(_ db: Database, repositories: Bool = false, extra: TimeInterval = 0) throws -> (Routine, Note) {
        var routine = Routine(title: repositories ? "Studio tools" : "Morning reading",
                              action: repositories ? .githubStars : .feed, schedule: .daily(minute: 480))
        routine.source = repositories ? "photobook" : station
        routine.enabled = false
        let entries = repositories ?
            [RoutineEntry(key: "9", title: "studio/printer", detail: "Soft proofing",
                          url: URL(string: "https://github.com/studio/printer"), language: "Swift")] :
            [RoutineEntry(key: "a", title: "용지", detail: "A [[Private note]] and a [link](https://example.org/other)",
                          url: URL(string: one)),
             RoutineEntry(key: "b", title: "Address unavailable", detail: "", url: nil)]
        let date = day.addingTimeInterval(extra)
        let note = try XCTUnwrap(RoutineDigest.feed(routine, entries: entries, at: date).note)
        try db.save(note)
        try db.save(routine)
        var run = RoutineRun(routineID: routine.id, startedAt: date, scheduled: true)
        run.noteID = note.id
        run.status = .succeeded
        try db.save(run)
        return (routine, note)
    }

    func testOriginsFiltersOrderingAndRemovedSchedule() throws {
        let db = try database()
        let (job, note) = try add(db)
        try add(db, repositories: true, extra: 25)
        let queue = try ReadingQueue(database: db)
        XCTAssertEqual(queue.items.map(\.title), ["studio/printer", "용지", "Address unavailable"])
        XCTAssertEqual(queue.filtered(.unread).count, 3)
        XCTAssertEqual(queue.filtered(.read).count, 0)
        XCTAssertEqual(queue.filtered(.saved).count, 0)
        XCTAssertEqual(queue.filtered(provider: .githubStars).first?.item.article.language, "Swift")
        XCTAssertEqual(queue.filtered(provider: .githubStars).first?.item.source, "@photobook")
        XCTAssertEqual(queue.filtered(provider: .feed, routine: job.id, digest: note.id, query: "용지").first?.item.source, "example.org")
        XCTAssertEqual(queue.filtered(provider: .githubStars, routine: job.id).count, 0)
        XCTAssertEqual(queue.filtered(digest: note.id).count, 2)
        XCTAssertEqual(queue.filtered(query: "soft PROOF").count, 1)
        XCTAssertEqual(queue.filtered(query: "@photobook").count, 1)
        XCTAssertEqual(queue.filtered(query: "용지".decomposedStringWithCanonicalMapping).count, 1)
        XCTAssertEqual(queue.filtered(query: "Ｓｗｉｆｔ").count, 1)
        try RoutineService(database: db).delete(job.id)
        let restored = try ReadingQueue(database: db)
        XCTAssertEqual(restored.filtered(routine: job.id).count, 0)
        XCTAssertEqual(restored.filtered(digest: note.id).count, 2)
        XCTAssertNil(restored.filtered(digest: note.id).first?.item.routineTitle)
        XCTAssertEqual(restored.items.map(\.id), queue.items.map(\.id))
    }

    func testIndependentStatesReopenUndoAndStaleRequests() throws {
        let db = try database()
        let (_, note) = try add(db)
        let second = try Database(url: db.url)
        let service = ReadingQueueService(database: db)
        let other = ReadingQueueService(database: second)
        let initial = try ReadingQueue(database: db).filtered()
        let firstChange = try XCTUnwrap(service.mark(initial[0], read: true))
        XCTAssertThrowsError(try other.mark(initial[0], read: true))
        let secondChange = try XCTUnwrap(other.mark(initial[1], read: true))
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.read).count, 2)
        let receipt = try XCTUnwrap(db.get(ReadingReceipt.self, id: note.id))
        let encoded = String(decoding: try Database.encoder().encode(receipt), as: UTF8.self)
        XCTAssertFalse(encoded.contains("example.org"))
        XCTAssertFalse(encoded.contains("용지"))
        try service.undo(firstChange)
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.read).map(\.id), [initial[1].id])
        XCTAssertThrowsError(try service.undo(firstChange))
        try other.undo(secondChange)
        XCTAssertEqual(try db.all(ReadingReceipt.self), [])
        XCTAssertNil(try service.mark(initial[0], read: false))
        XCTAssertEqual(try second.get(Note.self, id: note.id), note)
    }

    func testSaveActualURLAndTaskDraftWithoutFetching() throws {
        let db = try database()
        let (_, digest) = try add(db)
        let prior = Note(title: "Private note", body: "Do not attach")
        try db.save(prior)
        let item = try XCTUnwrap(ReadingQueue(database: db).items.first)
        let service = ReadingQueueService(database: db)
        let task = try service.draft(for: item)
        XCTAssertTrue(task.notes.contains(one))
        XCTAssertTrue(task.notes.contains(DaymarkLink.record(.note, digest.id).address))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        let preview = try ReadingQueueService.preview(item)
        XCTAssertEqual(preview.address, one)
        XCTAssertEqual(try db.all(Note.self).count, 2)
        let receipt = try service.save(preview)
        XCTAssertEqual(receipt.source.body, preview.body)
        XCTAssertEqual(receipt.source.links, [digest.id])
        XCTAssertEqual(receipt.source.sourceURL, one)
        XCTAssertEqual(receipt.source.tags, ["reading"])
        let linked = try LibraryIndex(notes: db.all(Note.self)).related(to: receipt.source.id, includeSuggestions: false)
        XCTAssertEqual(linked.map(\.id), [digest.id])
        XCTAssertThrowsError(try service.save(preview))
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.saved).first?.item.id, item.id)
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.unread).count, 2)
        try service.undo(receipt)
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.saved).count, 0)
    }

    func testExistingSourceAndRepeatedCoveragePreserveAllReports() throws {
        let db = try database()
        try add(db)
        try add(db, extra: 300)
        let before = try ReadingQueue(database: db)
        let primary = before.items[0]
        XCTAssertEqual(primary.otherReports, 1)
        XCTAssertNotEqual(primary.id, before.items[2].id)
        let pending = try ReadingQueueService.preview(primary)
        var existing = Note(title: "Authored note", body: "Edited original")
        existing.sourceURL = "https://EXAMPLE.ORG/essay?fbclid=user"
        try db.save(existing)
        let queue = try ReadingQueue(database: db)
        XCTAssertEqual(queue.filtered(.saved).count, 2)
        XCTAssertEqual(queue.filtered(.saved).first?.item.matchingNotes.first?.id, existing.id)
        XCTAssertEqual(queue.filtered(.saved).first?.item.matchingNotes.first?.fromItem, false)
        XCTAssertThrowsError(try ReadingQueueService.preview(queue.items[0]))
        XCTAssertThrowsError(try ReadingQueueService(database: db).save(pending))
        XCTAssertEqual(try db.get(Note.self, id: existing.id)?.body, existing.body)
    }

    func testMissingLinkSourceRenamedAndUndoNeverDeletesEdits() throws {
        let db = try database()
        let (_, digest) = try add(db)
        let service = ReadingQueueService(database: db)
        let item = try XCTUnwrap(ReadingQueue(database: db).items.last)
        XCTAssertNil(item.article.website)
        let receipt = try service.save(ReadingQueueService.preview(item))
        XCTAssertNil(receipt.source.sourceURL)
        var revised = receipt.source
        revised.title = "소재"
        let current = receipt.source
        try LibraryDocuments.save(revised, replacing: current, in: db)
        let after = try ReadingQueue(database: db)
        XCTAssertEqual(after.filtered(.saved).first?.id, item.id)
        XCTAssertEqual(after.items.last?.matchingNotes.first?.title, revised.title)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try db.get(Note.self, id: receipt.source.id)?.links, [digest.id])
    }

    func testSourceAndQuestionAreAtomicAndUndoChecksNewBacklinks() throws {
        let db = try database()
        let (_, digest) = try add(db)
        let research = ResearchService(database: db)
        let queue = ReadingQueueService(database: db)
        let questionID = try research.saveQuestion(title: "How many proofs?", taskID: nil)
        let initial = try XCTUnwrap(db.get(ResearchQuestion.self, id: questionID))
        let item = try XCTUnwrap(ReadingQueue(database: db).items.first)
        let review = try ReadingQueueService.preview(item, question: initial)
        try research.attach([digest.id], to: initial)
        XCTAssertThrowsError(try queue.save(review))
        XCTAssertEqual(try db.all(Note.self).count, 1)
        let current = try XCTUnwrap(db.get(ResearchQuestion.self, id: questionID))
        let saved = try queue.save(ReadingQueueService.preview(item, question: current))
        let ids = try db.get(ResearchQuestion.self, id: questionID)?.sourceIDs
        XCTAssertEqual(ids, [digest.id, saved.source.id])
        var link = Note(title: "Further reading")
        link.links = [saved.source.id]
        try db.save(link)
        XCTAssertThrowsError(try queue.undo(saved))
        XCTAssertEqual(try db.get(ResearchQuestion.self, id: questionID)?.sourceIDs, ids)
        try db.delete(Note.self, id: link.id)
        try queue.undo(saved)
        XCTAssertEqual(try db.get(ResearchQuestion.self, id: questionID), current)
        XCTAssertNil(try db.get(Note.self, id: saved.source.id))
    }

    func testEditedAndRemovedDigestsReleaseLocalReceiptsAndBlockStaleActions() throws {
        for editing in [true, false] {
            let db = try database()
            let (_, note) = try add(db)
            let entry = try XCTUnwrap(ReadingQueue(database: db).filtered().first)
            let service = ReadingQueueService(database: db)
            let saved = try ReadingQueueService.preview(entry.item)
            let receipt = try XCTUnwrap(service.mark(entry, read: true))
            if editing {
                var revised = note
                revised.body += " changed"
                try LibraryDocuments.save(revised, replacing: note, in: db)
            } else {
                try LibraryDocuments.delete(note, in: db)
            }
            XCTAssertThrowsError(try service.save(saved))
            XCTAssertThrowsError(try service.undo(receipt))
            XCTAssertThrowsError(try service.draft(for: entry.item))
            XCTAssertThrowsError(try service.mark(entry, read: true))
            XCTAssertTrue(try ReadingQueue(database: db).items.isEmpty)
            XCTAssertTrue(try db.all(ReadingReceipt.self).isEmpty)
        }
    }

    func testBatchAcrossDigestsRejectsStaleRowsAndUndoPreservesLaterEdits() throws {
        let db = try database()
        try add(db)
        let (_, second) = try add(db, repositories: true, extra: 15)
        let reader = ReadingQueueService(database: db)
        let initial = try ReadingQueue(database: db).filtered(.unread)
        XCTAssertThrowsError(try ReadingQueueService.Review([]))
        XCTAssertThrowsError(try ReadingQueueService.Review([initial[0], initial[0]]))
        let all = try ReadingQueueService.Review(initial)
        let one = try XCTUnwrap(reader.mark(initial.last!, read: true))
        XCTAssertThrowsError(try reader.markRead(all))
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.read).map(\.id), [initial.last!.id])
        XCTAssertThrowsError(try ReadingQueueService.Review(ReadingQueue(database: db).filtered()))
        try reader.undo(one)
        let receipt = try reader.markRead(all)
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.read).count, initial.count)
        XCTAssertEqual(try db.all(ReadingReceipt.self).count, 2)
        let star = try XCTUnwrap(ReadingQueue(database: db).filtered(.read, digest: second.id).first)
        let recent = try XCTUnwrap(reader.mark(star, read: false))
        XCTAssertThrowsError(try reader.undo(receipt))
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.read).count, initial.count - 1)
        try reader.undo(recent)
        try reader.undo(receipt)
        XCTAssertTrue(try db.all(ReadingReceipt.self).isEmpty)
    }

    func testBatchLimitAndAllOrNothingWithMissingDigest() throws {
        let db = try database()
        try add(db)
        let (_, previous) = try add(db, repositories: true)
        let entries = try ReadingQueue(database: db).filtered(.unread)
        let review = try ReadingQueueService.Review(entries)
        try LibraryDocuments.delete(previous, in: db)
        XCTAssertThrowsError(try ReadingQueueService(database: db).markRead(review))
        XCTAssertTrue(try db.all(ReadingReceipt.self).isEmpty)
        for days in 1...50 { try add(db, extra: Double(days) * 86_400) }
        let all = try ReadingQueue(database: db).filtered()
        XCTAssertThrowsError(try ReadingQueueService.Review(all))
        let hundred = try ReadingQueueService.Review(Array(all.prefix(100)))
        let saved = try ReadingQueueService(database: db).markRead(hundred)
        XCTAssertEqual(try ReadingQueue(database: db).filtered(.read).count, 100)
        try ReadingQueueService(database: db).undo(saved)
        XCTAssertTrue(try db.all(ReadingReceipt.self).isEmpty)
    }

    func testReplacementDigestInSameSlotCannotAdoptOldAttribution() throws {
        let db = try database()
        let (_, original) = try add(db)
        let entry = try XCTUnwrap(ReadingQueue(database: db).items.last)
        let service = ReadingQueueService(database: db)
        let saved = try service.save(ReadingQueueService.preview(entry))
        try LibraryDocuments.delete(original, in: db)
        let article = NoteDigest.Article(title: "Different", detail: "A different source", address: nil)
        let digest = NoteDigest.reading(articles: [article, article], repositories: false, firstRun: true)
        var replacement = Note(title: original.title, body: digest.markdown)
        replacement.id = original.id
        replacement.digest = digest
        try db.save(replacement)
        let queue = try ReadingQueue(database: db)
        XCTAssertNil(queue.entry(entry.id))
        XCTAssertEqual(queue.items.count, 2)
        XCTAssertEqual(queue.filtered(.saved).count, 0)
        XCTAssertNotNil(try db.get(Note.self, id: saved.source.id))
    }

    func testMalformedOrMismatchedDigestDoesNotCreateRows() throws {
        var note = Note(title: "Broken", body: "A normal note")
        let article = NoteDigest.Article(title: "Broken", detail: "", address: "file:///tmp/untrusted")
        note.digest = .reading(articles: [article], repositories: false, firstRun: false)
        XCTAssertTrue(ReadingQueue(notes: [note]).items.isEmpty)
        let db = try database()
        let (_, valid) = try add(db)
        note.digest = valid.digest
        XCTAssertTrue(ReadingQueue(notes: [note]).items.isEmpty)
    }
}
