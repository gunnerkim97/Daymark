import XCTest
@testable import DaymarkCore

final class TimeEstimateTests: XCTestCase {
    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("time.sqlite"))
    }

    private func zone(_ id: String) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: id))
        return calendar
    }

    private func work(_ task: WorkItem?, at end: Date, seconds: Int) -> FocusSession {
        var session = FocusSession(task: task, minutes: 480, now: end.addingTimeInterval(-Double(seconds)))
        session.finish(at: end)
        return session
    }

    func testCompletionWindowUsesHistoryAndEntryWindowUsesOnlyFinishedWork() throws {
        let calendar = try zone("Asia/Seoul")
        let last = try TimeEstimateLog.parseEnd("2025-04-11T12:00:00+09:00")
        let first = try TimeEstimateLog.parseEnd("2025-04-05T00:00:00+09:00")
        let following = try TimeEstimateLog.parseEnd("2025-04-12T00:00:00+09:00")
        let project = UUID()
        var paired = WorkItem(title: "사진 선택")
        paired.projectID = project
        paired.duration = 30
        paired.completedAt = first
        var missing = WorkItem(title: "Proof")
        missing.completedAt = last
        var zero = WorkItem(title: "Zero seconds")
        zero.completedAt = last
        let open = WorkItem(title: "Ongoing")
        var later = WorkItem(title: "Tomorrow")
        later.completedAt = following
        let tasks = [paired, missing, zero, open, later]
        let history = work(paired, at: first.addingTimeInterval(-1), seconds: 1201)
        let followUp = work(paired, at: last, seconds: 600)
        let sessions = [
            history, followUp, work(paired, at: following, seconds: 300),
            work(zero, at: last, seconds: 0), work(open, at: last, seconds: 65),
            work(WorkItem(title: "Gone"), at: last, seconds: 9), work(nil, at: first, seconds: 31),
            FocusSession(task: paired, minutes: 5, now: last), FocusSession(breakMinutes: 5, now: last)
        ]
        let report = TimeEstimateReport(through: last, tasks: tasks, sessions: sessions, calendar: calendar)
        XCTAssertEqual(report.start, first)
        XCTAssertEqual(report.compared.map(\.id), [paired.id])
        XCTAssertEqual(Set(report.missing.map(\.id)), [missing.id, zero.id])
        XCTAssertTrue(report.missing.allSatisfy { $0.differenceSeconds == nil && $0.draftMinutes == nil })
        let row = try XCTUnwrap(report.compared.first)
        XCTAssertEqual(row.sessions, [followUp, history])
        XCTAssertEqual(row.recordedSeconds, 1801)
        XCTAssertEqual(row.differenceSeconds, 1)
        XCTAssertEqual(row.draftMinutes, 31)
        XCTAssertEqual(report.totals.estimatedSeconds, 1800)
        XCTAssertEqual(report.totals.earlierSeconds, 1201)
        XCTAssertEqual(report.totals.periodSeconds, 705)
        XCTAssertEqual(report.totals.entries, 5)
        XCTAssertEqual(report.groups[.missingTask]?.timerSeconds, 9)
        XCTAssertEqual(report.groups[.openFocus]?.timerSeconds, 31)
        XCTAssertEqual(report.groups[.unassigned]?.timerSeconds, 65)
        let filtered = TimeEstimateReport(through: last, tasks: tasks, sessions: sessions, group: .project(project), calendar: calendar)
        XCTAssertEqual(filtered.entries, [followUp])
        XCTAssertEqual(filtered.totals, report.groups[.project(project)])
        XCTAssertEqual(filtered.totals.completed, 1)
        XCTAssertEqual(ReviewWeek(through: last, tasks: tasks, sessions: sessions, reflections: [], calendar: calendar).totals.sessions,
                       report.entries.count)
        paired.completedAt = nil
        paired.projectID = nil
        let reopened = TimeEstimateReport(through: last, tasks: [paired], sessions: [followUp], calendar: calendar)
        XCTAssertTrue(reopened.compared.isEmpty)
        XCTAssertEqual(reopened.groups[.unassigned]?.periodSeconds, 600)
    }

    func testCivilBoundariesDSTAndDurationWithoutPauseTime() throws {
        let losAngeles = try zone("America/Los_Angeles")
        let seoul = try zone("Asia/Seoul")
        let before = try TimeEstimateLog.parseEnd("2025-11-02T01:45:00-07:00")
        let after = try TimeEstimateLog.parseEnd("2025-11-02T01:15:00-08:00")
        XCTAssertEqual(after.timeIntervalSince(before), 1800)
        var task = WorkItem(title: "Overnight")
        task.completedAt = after
        var paused = FocusSession(task: task, minutes: 120, now: before)
        paused.pause(at: before.addingTimeInterval(600))
        paused.resume(at: after.addingTimeInterval(-600))
        paused.finish(at: after)
        let crossing = work(task, at: try TimeEstimateLog.parseEnd("2025-11-02T00:01:00-07:00"), seconds: 600)
        let report = TimeEstimateReport(through: after, days: 1, tasks: [task], sessions: [crossing, paused], calendar: losAngeles)
        XCTAssertEqual(report.totals.timerSeconds, 1800)
        XCTAssertEqual(report.totals.recordedSeconds, 1800)
        let prior = try TimeEstimateLog.parseEnd("2025-11-01T22:00:00-07:00")
        let here = TimeEstimateReport(through: prior, days: 1, tasks: [task], sessions: [paused], calendar: losAngeles)
        let there = TimeEstimateReport(through: prior, days: 1, tasks: [task], sessions: [paused], calendar: seoul)
        XCTAssertEqual(here.totals.completed, 0)
        XCTAssertEqual(there.totals.compared, 1)
        for days in [7, 30, 90] {
            let result = TimeEstimateReport(through: after, days: days, tasks: [], sessions: [], calendar: losAngeles)
            XCTAssertEqual(losAngeles.dateComponents([.day], from: result.start, to: result.through).day, days - 1)
        }
        let long = (1...4).map { work(task, at: after.addingTimeInterval(Double(-$0 * 28_800)), seconds: 28_800) }
        let multiDay = TimeEstimateReport(through: after, tasks: [task], sessions: long, calendar: losAngeles)
        XCTAssertNil(try XCTUnwrap(multiDay.compared.first).draftMinutes)
    }

    func testMidnightDSTGapDoesNotShiftTheOtherEndpoint() throws {
        let zone = try zone("America/Sao_Paulo")
        let first = try TimeEstimateLog.parseEnd("2018-10-29T00:00:00-03:00")
        let last = try TimeEstimateLog.parseEnd("2018-11-04T14:00:00-02:00")
        let next = try TimeEstimateLog.parseEnd("2018-11-05T00:25:00-02:00")
        let report = TimeEstimateReport(through: last, tasks: [], sessions: [work(nil, at: next, seconds: 300)], calendar: zone)
        XCTAssertEqual(report.start, first)
        XCTAssertTrue(report.entries.isEmpty)
    }

    func testManualLogDoesNotChangeTaskOrClockAndProtectsPauseSpans() throws {
        let db = try store()
        let log = TimeEstimateLog(database: db)
        let end = try TimeEstimateLog.parseEnd("2025-04-01T12:30:00Z")
        let now = end.addingTimeInterval(3600)
        var task = WorkItem(title: "Proofreading")
        task.completedAt = end
        task.createdAt = end.addingTimeInterval(-7200)
        try db.storeTask(task)
        let row = try log.add(taskID: task.id, minutes: 30, endedAt: end, now: now).session
        XCTAssertTrue(row.isManual)
        XCTAssertFalse(row.active)
        XCTAssertEqual(row.elapsed(at: now), 1800)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), task)
        XCTAssertThrowsError(try log.add(taskID: UUID(), minutes: 30, endedAt: end))
        XCTAssertThrowsError(try log.add(taskID: task.id, minutes: 1, endedAt: end.addingTimeInterval(59)))
        XCTAssertThrowsError(try log.add(taskID: task.id, minutes: 480, endedAt: now.addingTimeInterval(1), now: now))
        XCTAssertThrowsError(try log.add(taskID: task.id, minutes: Int.max, endedAt: end))
        var timer = FocusSession(task: task, minutes: 30, now: end)
        timer.pause(at: end.addingTimeInterval(10))
        try db.save(timer)
        XCTAssertThrowsError(try log.add(taskID: task.id, minutes: 10, endedAt: now, now: now))
        XCTAssertEqual(try db.get(FocusSession.self, id: timer.id), timer)
        timer.finish(at: now)
        try db.save(timer)
        XCTAssertThrowsError(try log.add(taskID: task.id, minutes: 10, endedAt: now, now: now))
        XCTAssertThrowsError(try log.correct(timer, minutes: 1, endedAt: now))
        let adjacent = try log.add(taskID: task.id, minutes: 1, endedAt: row.startedAt, now: now)
        XCTAssertEqual(try db.all(FocusSession.self).count, 3)
        try log.undo(adjacent)
        XCTAssertEqual(try db.all(FocusSession.self).count, 2)
        let restored = try Database(url: db.url)
        XCTAssertEqual(try restored.get(FocusSession.self, id: row.id), row)
    }

    func testCorrectAndUndoProtectLaterEditsAndIntervals() throws {
        let db = try store()
        let service = TimeEstimateLog(database: db)
        let end = try TimeEstimateLog.parseEnd("2025-02-01T09:00:00Z")
        let task = WorkItem(title: "Verify caption")
        try db.storeTask(task)
        let added = try service.add(taskID: task.id, minutes: 45, endedAt: end)
        let marked = try FocusService(database: db).mark(added.session, text: "Return to page 3")
        XCTAssertThrowsError(try service.correct(added.session, minutes: 30, endedAt: end))
        XCTAssertThrowsError(try service.undo(added))
        let updated = try service.correct(marked, minutes: 30, endedAt: end)
        XCTAssertEqual(updated.session.id, added.session.id)
        XCTAssertEqual(updated.session.cue, marked.cue)
        let conflicting = try service.add(taskID: task.id, minutes: 15, endedAt: updated.session.startedAt)
        XCTAssertThrowsError(try service.undo(updated))
        try service.undo(conflicting)
        try service.undo(updated)
        XCTAssertEqual(try db.get(FocusSession.self, id: marked.id), marked)
        XCTAssertThrowsError(try service.restoreDeleted(marked))
        try db.delete(FocusSession.self, id: marked.id)
        let replacement = try service.add(taskID: task.id, minutes: 5, endedAt: end)
        XCTAssertThrowsError(try service.restoreDeleted(marked))
        try service.undo(replacement)
        try service.restoreDeleted(marked)
        XCTAssertEqual(try db.get(FocusSession.self, id: marked.id), marked)
    }

    func testPastTimestampValidationAndArchiveCompatibility() throws {
        for text in ["2025-02-29T13:00:00Z", "2025-01-01T13:00:00", "2025-01-01T13:00:00Zjunk", "2025-04-23"] {
            XCTAssertThrowsError(try TimeEstimateLog.parseEnd(text))
        }
        let db = try store(), target = try store()
        let task = WorkItem(title: "Review")
        try db.storeTask(task)
        let end = try TimeEstimateLog.parseEnd("2025-02-01T09:00:00Z")
        let entry = try TimeEstimateLog(database: db).add(taskID: task.id, minutes: 30, endedAt: end).session
        let legacy = work(task, at: end.addingTimeInterval(-2000), seconds: 1)
        let oldData = try Database.encoder().encode(legacy)
        XCTAssertFalse(String(decoding: oldData, as: UTF8.self).contains("entered"))
        XCTAssertFalse(try Database.decoder().decode(FocusSession.self, from: oldData).isManual)
        try db.save(legacy)
        let bytes = try ArchiveIO.export(.json, from: db)
        let preview = try ArchiveIO.preview(bytes, format: .json, in: target)
        _ = try preview.merge()
        XCTAssertEqual(try target.get(FocusSession.self, id: entry.id), entry)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        var rows = try XCTUnwrap(document["focusHistory"] as? [[String: Any]])
        let index = try XCTUnwrap(rows.firstIndex { $0["entered"] as? Bool == true })
        rows[index]["accumulated"] = 17
        document["focusHistory"] = rows
        let invalid = try JSONSerialization.data(withJSONObject: document)
        XCTAssertThrowsError(try ArchiveIO.preview(invalid, format: .json, in: target))
    }
}
