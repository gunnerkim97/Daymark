import XCTest
@testable import DaymarkCore

final class HandoffTests: XCTestCase {
    private func workspace() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("bookmarks.sqlite"))
    }

    private func task(in db: Database) throws -> WorkItem {
        var row = WorkItem(title: "Send the proof")
        row.steps = [Step(title: "First pass"), Step(title: "Check captions")]
        row.steps[0].isDone = true
        row.minute = 672
        row.day = TaskCapture.date("2031-03-16")
        row.deadline = TaskCapture.date("2031-03-19")
        try db.storeTask(row)
        return try XCTUnwrap(db.get(WorkItem.self, id: row.id))
    }

    func testTaskBookmarkPreservesTaskAndDetectsIndependentChanges() throws {
        let db = try workspace()
        let item = try task(in: db)
        let service = HandoffService(database: db)
        let note = Note(title: "Riverside", body: "Confidential text")
        var question = ResearchQuestion(title: "Interview choices")
        question.reviewedIDs = [UUID(), UUID(), UUID()]
        var run = AgentRun(title: "Caption review", agent: "Test", provider: .external)
        run.prompt = "Confidential instructions"
        run.status = .running
        try db.save(note)
        try db.save(question)
        try db.save(run)
        let receipt = try service.save(task: item, replacing: nil, next: "  교정지 검토  ", step: item.steps[1].id,
                                       targets: [.init(.note, note.id), .init(.question, question.id), .init(.run, run.id)])
        let mark = try XCTUnwrap(receipt.after)
        XCTAssertNotEqual(mark.id, item.id)
        XCTAssertEqual(mark.nextAction, "교정지 검토")
        XCTAssertEqual(try db.get(WorkItem.self, id: item.id), item)
        let json = try Database.encoder().encode(mark)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("Confidential"))
        let reopened = try Database(url: db.url)
        let inspector = HandoffService(database: reopened)
        XCTAssertEqual(try inspector.bookmark(for: item.id), mark)
        XCTAssertTrue(mark.changes(in: item).isEmpty)
        for link in mark.links {
            XCTAssertEqual(try inspector.resolve(link.target, comparedTo: link)?.changed, false)
        }
        run.status = .completed
        try reopened.save(run)
        let link = mark.links[2]
        XCTAssertEqual(try service.resolve(link.target, comparedTo: link)?.changed, true)
        var edited = item
        edited.day = TaskCapture.date("2031-03-17")
        edited.progress = .doing
        edited.deadline = nil
        edited.steps[1].isDone = true
        XCTAssertEqual(mark.changes(in: edited), [.stage, .schedule, .deadline, .checklist, .stepDone])
        edited.steps.removeLast()
        XCTAssertEqual(mark.changes(in: edited).last, .stepMissing)
    }

    func testTaskBookmarkStaleSaveAndUndoAcrossConnections() throws {
        let db = try workspace()
        let other = try Database(url: db.url)
        let service = HandoffService(database: db)
        let item = try task(in: db)
        let first = try service.save(task: item, replacing: nil, next: "Part 1")
        let mark = try XCTUnwrap(first.after)
        let second = try HandoffService(database: other).save(task: item, replacing: mark, next: "Part 2")
        XCTAssertThrowsError(try service.save(task: item, replacing: mark, next: "Part 3"))
        XCTAssertThrowsError(try service.clear(mark))
        XCTAssertThrowsError(try service.undo(first))
        try service.undo(second)
        XCTAssertEqual(try service.bookmark(for: item.id), mark)
        let receipt = try service.clear(mark)
        try service.undo(receipt)
        XCTAssertEqual(try service.bookmark(for: item.id), mark)
        var stale = item
        stale.title = "Second edit"
        try other.storeTask(stale)
        XCTAssertThrowsError(try service.save(task: item, replacing: mark, next: "Old title"))
        let removed = try service.clear(mark)
        try other.delete(WorkItem.self, id: item.id)
        XCTAssertThrowsError(try service.undo(removed))
        XCTAssertNil(try service.bookmark(for: item.id))
    }

    func testTaskBookmarkBoundsAndPreservingDisabledLinks() throws {
        let db = try workspace()
        let item = try task(in: db)
        let service = HandoffService(database: db)
        let note = Note(title: "Caption")
        try db.save(note)
        let target = TaskHandoff.Target(.note, note.id)
        XCTAssertThrowsError(try service.save(task: item, replacing: nil, next: " "))
        XCTAssertThrowsError(try service.save(task: item, replacing: nil, next: "A", step: item.steps[0].id))
        XCTAssertThrowsError(try service.save(task: item, replacing: nil, next: "A", targets: [target, target]))
        XCTAssertThrowsError(try service.save(task: item, replacing: nil, next: "A", targets: [target], preserving: [target]))
        let mark = try XCTUnwrap(service.save(task: item, replacing: nil, next: "A", targets: [target]).after)
        try db.delete(Note.self, id: note.id)
        XCTAssertNil(try service.resolve(target))
        XCTAssertThrowsError(try service.save(task: item, replacing: mark, next: "B", targets: [target]))
        let kept = try service.save(task: item, replacing: mark, next: "C", targets: [target], preserving: [target])
        XCTAssertEqual(kept.after?.links, mark.links)
    }

    func testTaskBookmarkPortableSelectionAndSQLiteRestore() throws {
        let db = try workspace()
        let item = try task(in: db)
        let service = HandoffService(database: db)
        let note = Note(title: "Private title")
        let question = ResearchQuestion(title: "Private research")
        let run = AgentRun(title: "Private result", agent: "Test", provider: .external)
        try db.save(note)
        try db.save(question)
        try db.save(run)
        let saved = try XCTUnwrap(service.save(task: item, replacing: nil, next: "Next move",
            targets: [.init(.run, run.id), .init(.note, note.id), .init(.question, question.id)]).after)
        let snapshot = try ArchiveIO.workspace(in: db)
        XCTAssertEqual(snapshot.unresolvedLinks(in: [.bookmarks]), 3)
        XCTAssertEqual(Set(snapshot.missingSections(in: [.bookmarks])), Set([.tasks, .notes, .research]))
        let data = try snapshot.data(sections: [.bookmarks])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("Next move"))
        XCTAssertFalse(text.contains("Private"))
        XCTAssertFalse(text.contains(run.id.uuidString))
        let local = try workspace()
        let plan = try ArchiveIO.preview(data, format: .json, in: local)
        XCTAssertEqual(plan.additions, 1)
        try plan.merge()
        let imported = try HandoffService(database: local).bookmark(for: item.id)
        XCTAssertEqual(imported, saved.portable)
        let all = try snapshot.data()
        try ArchiveIO.preview(all, format: .json, in: local).merge()
        XCTAssertEqual(try local.get(WorkItem.self, id: item.id), item)
        XCTAssertEqual(try ArchiveIO.preview(all, format: .json, in: db).additions, 0)
        XCTAssertEqual(try service.bookmark(for: item.id), saved)
        let backup = db.url.deletingLastPathComponent().appendingPathComponent("copy.sqlite")
        let copy = try BackupFiles.save(from: db, to: backup)
        XCTAssertEqual(copy.report.recovery?.counts[.bookmarks], 1)
        XCTAssertEqual(copy.report.recovery?.skippedRunLinks, 1)
        let inventory = try BackupStatus(workspace: db.url)
        XCTAssertEqual(inventory.receipt?.count(.bookmarks), 1)
        XCTAssertEqual(inventory.changed, [])
        let restored = try workspace()
        let recovery = try ArchiveIO.preview(Data(contentsOf: backup), format: .sqlite, in: restored)
        XCTAssertEqual(recovery.ignoredRunLinks, 1)
        try recovery.merge()
        XCTAssertEqual(try HandoffService(database: restored).bookmark(for: item.id), saved.portable)
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: all) as? [String: Any])
        dict["bookmarks"] = nil
        let legacy = try JSONSerialization.data(withJSONObject: dict)
        XCTAssertEqual(try ArchiveIO.preview(legacy, format: .json, in: workspace()).additions, 3)
        var bad = try XCTUnwrap((JSONSerialization.jsonObject(with: data) as? [String: Any])?["bookmarks"] as? [[String: Any]])
        bad[0]["taskID"] = UUID().uuidString
        dict["bookmarks"] = bad
        let tampered = try JSONSerialization.data(withJSONObject: dict)
        XCTAssertThrowsError(try ArchiveIO.preview(tampered, format: .json, in: local))
    }

    func testTaskBookmarkStaysOnOneOccurrenceAndProtectsTheNextFromUndo() throws {
        let db = try workspace()
        var item = try task(in: db)
        item.repetition = .daily
        try db.storeTask(item)
        let service = HandoffService(database: db)
        try service.save(task: item, replacing: nil, next: "Current occurrence")
        let done = try Triage(database: db).toggle(item)
        let next = try XCTUnwrap(done.spawned)
        XCTAssertNil(try service.bookmark(for: next.id))
        try service.save(task: next, replacing: nil, next: "Second occurrence")
        XCTAssertThrowsError(try Triage(database: db).undo(done))
        XCTAssertEqual(try service.bookmark(for: item.id)?.nextAction, "Current occurrence")
        XCTAssertEqual(try service.bookmark(for: next.id)?.nextAction, "Second occurrence")
    }
}
