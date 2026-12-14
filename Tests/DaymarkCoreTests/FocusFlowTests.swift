import XCTest
@testable import DaymarkCore

final class FocusFlowTests: XCTestCase {
    private let instant = Date(timeIntervalSince1970: 1_800_000_000)
    private func store() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("Focus.sqlite"))
    }

    func testOneSharedTimerSurvivesReconnectAndDiscardsFinishedBreaks() throws {
        let db = try store()
        let service = FocusService(database: db)
        let work = try service.start(.work(nil), minutes: 2, now: instant)
        XCTAssertThrowsError(try service.start(.rest, minutes: 1, now: instant))
        let start = instant.addingTimeInterval(130)
        let rest = try service.start(.rest, minutes: 3, now: start)
        XCTAssertTrue(rest.isBreak)
        XCTAssertNil(rest.taskID)
        XCTAssertEqual(rest.targetSeconds, 180)
        XCTAssertThrowsError(try service.start(.work(nil), minutes: 5, now: start))
        XCTAssertThrowsError(try service.mark(rest, text: "Do this"))
        let paused = try service.change(rest) { $0.pause(at: start.addingTimeInterval(30)) }
        let second = FocusService(database: try Database(url: db.url))
        let fresh = try XCTUnwrap(second.database.get(FocusSession.self, id: rest.id))
        XCTAssertEqual(paused, fresh)
        XCTAssertEqual(fresh.remaining(at: start.addingTimeInterval(600)), 150)
        XCTAssertThrowsError(try service.change(rest) { $0.finish() })
        XCTAssertThrowsError(try service.start(.work(nil), minutes: 5, now: start.addingTimeInterval(600)))
        let resumed = try second.change(fresh) { $0.resume(at: start.addingTimeInterval(600)) }
        let ended = try second.change(resumed) { $0.finish(at: start.addingTimeInterval(800)) }
        XCTAssertEqual(ended.endedAt, start.addingTimeInterval(750))
        XCTAssertEqual(try db.all(FocusSession.self).count, 1)
        let saved = try XCTUnwrap(db.get(FocusSession.self, id: work.id))
        XCTAssertEqual(saved.accumulated, 120)
        XCTAssertEqual(saved.endedAt, instant.addingTimeInterval(120))
        XCTAssertEqual(DailyActivity.series(through: start, days: 1, tasks: [], sessions: [saved, ended]).first?.minutes, 2)
    }

    func testExpiredBreakAndClockLimits() throws {
        let db = try store()
        let service = FocusService(database: db)
        XCTAssertThrowsError(try service.start(.rest, minutes: 61, now: instant))
        XCTAssertThrowsError(try service.start(.work(nil), minutes: 0, now: instant))
        let rest = try service.start(.rest, minutes: 1, now: instant)
        let later = instant.addingTimeInterval(500)
        // A failed follow-up must roll back clock cleanup too.
        XCTAssertThrowsError(try service.start(.work(UUID()), minutes: 5, now: later))
        XCTAssertEqual(try db.get(FocusSession.self, id: rest.id), rest)
        let work = try service.start(.work(nil), minutes: 5, now: later)
        XCTAssertEqual(try db.all(FocusSession.self), [work])
        XCTAssertThrowsError(try service.change(rest) { $0.finish(at: later) })
        let stopped = try service.change(work) { $0.finish(at: instant) }
        XCTAssertEqual(stopped.endedAt, work.startedAt)
        XCTAssertEqual(stopped.accumulated, 0)
    }

    func testHandoffEditSurvivesExpiryAndRejectsConcurrentNotes() throws {
        let db = try store()
        let service = FocusService(database: db)
        let session = try service.start(.work(nil), minutes: 25, now: instant)
        let marked = try service.mark(session, text: "  사진 선별 🌊  ")
        XCTAssertEqual(marked.cue, "사진 선별 🌊")
        XCTAssertThrowsError(try service.mark(session, text: "Stale edit"))
        let ended = try service.change(session) { $0.finish(at: instant.addingTimeInterval(1_800)) }
        XCTAssertEqual(ended.cue, marked.cue)
        let updated = try service.mark(marked, text: "Page 2")
        XCTAssertEqual(updated.accumulated, 1500)
        XCTAssertEqual(updated.endedAt, ended.endedAt)
        XCTAssertThrowsError(try service.mark(updated, text: String(repeating: "a", count: 501)))
        XCTAssertThrowsError(try service.mark(updated, text: "Line\0break"))
        XCTAssertThrowsError(try service.change(ended) { $0.resume() })
        XCTAssertNil(try service.mark(updated, text: "   ").cue)
        try db.delete(FocusSession.self, id: session.id)
        XCTAssertThrowsError(try service.mark(updated, text: "Deleted"))
    }

    func testStepTogglePreservesUnrelatedEditsAndProtectsUndo() throws {
        let db = try store()
        let service = FocusService(database: db)
        var task = WorkItem(title: "Edit")
        let step = Step(title: "Intro")
        task.steps = [step, Step(title: "Outro")]
        try db.storeTask(task)
        task.title = "Updated"
        task.steps[1].isDone = true
        try db.storeTask(task)
        let checked = try service.toggleStep(taskID: task.id, step: step)
        XCTAssertTrue(checked.isDone)
        XCTAssertThrowsError(try service.toggleStep(taskID: task.id, step: step))
        let read = try XCTUnwrap(db.get(WorkItem.self, id: task.id))
        XCTAssertEqual(read.title, "Updated")
        XCTAssertTrue(read.steps.allSatisfy(\.isDone))
        XCTAssertFalse(read.isDone)
        XCTAssertEqual(try service.toggleStep(taskID: task.id, step: checked), step)
        let done = try db.setCompleted(task.id, done: true, at: instant)
        XCTAssertThrowsError(try service.toggleStep(taskID: task.id, step: step))
        XCTAssertThrowsError(try service.start(.work(done.id), minutes: 5))
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), done)
    }

    func testPortableNotesExcludeBreakTimersAndRejectInvalidAnnotations() throws {
        let source = try store(), destination = try store()
        let service = FocusService(database: source)
        let work = try service.start(.work(nil), minutes: 1, now: instant)
        let legacy = String(decoding: try Database.encoder().encode(work), as: UTF8.self)
        XCTAssertFalse(legacy.contains("\"rest\""))
        XCTAssertFalse(legacy.contains("\"cue\""))
        let marked = try service.mark(work, text: "Finish the cut")
        let ended = try service.change(marked) { $0.finish(at: instant.addingTimeInterval(70)) }
        let rest = try service.start(.rest, minutes: 5, now: instant.addingTimeInterval(80))
        let data = try ArchiveIO.export(.json, from: source)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(rest.id.uuidString))
        let proposal = try ArchiveIO.preview(data, format: .json, in: destination)
        let backup = try proposal.merge()
        defer { try? FileManager.default.removeItem(at: backup) }
        XCTAssertEqual(try destination.all(FocusSession.self), [ended])
        let invalid = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "Finish the cut", with: String(repeating: "X", count: 501))
        XCTAssertThrowsError(try ArchiveIO.preview(Data(invalid.utf8), format: .json, in: destination))
    }
}
