import XCTest
@testable import DaymarkCore

final class DiaryTests: XCTestCase {
    private var day: Date { DiaryDay.date("2026-12-14")! }
    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("diary.sqlite"))
    }

    func testTimeZoneAndLeapDayIdentity() throws {
        for zone in ["America/New_York", "Asia/Seoul", "Asia/Kathmandu", "Australia/Lord_Howe"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            for key in ["2024-02-29", "2026-11-01", "2026-03-08"] {
                let start = try XCTUnwrap(DiaryDay.date(key, calendar: calendar))
                let entry = DiaryEntry(day: start.addingTimeInterval(3600), calendar: calendar)
                XCTAssertEqual(entry.dayKey, key)
                XCTAssertEqual(entry.id, DiaryEntry(day: try XCTUnwrap(DiaryDay.date(key))).id)
                XCTAssertEqual(DiaryStrip(around: start, entries: [], drafts: [], trailing: true, calendar: calendar).days.last?.id, key)
            }
        }
        XCTAssertNil(DiaryDay.date("2023-02-29"))
    }

    func testMultipleDraftsAndRelaunch() throws {
        let db = try store()
        var page = DiaryEntry(day: day)
        page.title = "  바다  "
        page.text = "First line\n\n✏️ Cafe\u{301}\n\n한 줄 더.  "
        let first = try DiaryDraft(page).checkpoint(in: db)
        let other = try Database(url: db.url)
        let opened = try XCTUnwrap(other.get(DiaryDraft.self, id: first.id))
        XCTAssertEqual(Array(opened.entry.text.utf8), Array(page.text.utf8))
        XCTAssertNil(try db.get(DiaryEntry.self, id: page.id))
        let second = try opened.checkpoint(in: other)
        XCTAssertThrowsError(try first.checkpoint(in: db))
        XCTAssertThrowsError(try first.discard(in: db))
        XCTAssertThrowsError(try first.commit(in: db))
        let saved = try second.commit(in: other)
        XCTAssertEqual(try db.get(DiaryEntry.self, id: page.id), saved)
        XCTAssertEqual(Array(saved.text.utf8), Array(page.text.utf8))
        XCTAssertTrue(try db.all(DiaryDraft.self).isEmpty)
    }

    func testCompetingEntryEditsArePreservedAndComparedAgain() throws {
        let db = try store()
        let other = try Database(url: db.url)
        var first = DiaryDraft(DiaryEntry(day: day))
        first.entry.text = "My draft"
        let mine = try first.checkpoint(in: db)
        var theirDraft = DiaryDraft(DiaryEntry(day: day))
        theirDraft.entry.text = "Original elsewhere"
        let theirs = try theirDraft.commit(in: other)
        XCTAssertThrowsError(try mine.commit(in: db))
        XCTAssertEqual(try db.get(DiaryDraft.self, id: mine.id), mine)
        let compared = try mine.resolving(against: theirs, combine: true)
        var secondEdit = DiaryDraft(theirs)
        secondEdit.entry.text += "\nLater edit"
        let newer = try secondEdit.commit(in: other)
        XCTAssertThrowsError(try compared.commit(in: db))
        XCTAssertThrowsError(try theirs.delete(in: db))
        let value = try mine.resolving(against: newer, combine: true).commit(in: db)
        XCTAssertEqual(value.text, "Original elsewhere\nLater edit\n\nMy draft")
        XCTAssertEqual(try db.all(DiaryEntry.self).count, 1)
        try value.delete(in: db)
        XCTAssertTrue(try other.all(DiaryEntry.self).isEmpty)
        XCTAssertThrowsError(try DiaryDraft(value).commit(in: other))
    }

    func testHappenedPlannedAndLookingBack() throws {
        let db = try store()
        let now = day.addingTimeInterval(8 * 3600)
        var finished = WorkItem(title: "Made the print")
        finished.day = day.addingTimeInterval(-86_400)
        finished.completedAt = now
        var later = WorkItem(title: "Unfinished")
        later.day = day
        later.minute = 720
        var session = FocusSession(task: later, minutes: 12, now: day.addingTimeInterval(-600))
        session.finish(at: day.addingTimeInterval(120))
        var rest = FocusSession(breakMinutes: 5, now: day)
        rest.finish(at: now)
        let ongoing = FocusSession(task: finished, minutes: 25, now: now)
        var brief = BriefPlan(day: day)
        brief.intention = "See the studio"
        var reflection = DailyRecord(day: day)
        reflection.win = "Made it"
        reflection.next = "Review next week"
        var entries = [DiaryEntry]()
        for key in ["2025-12-14", "2026-12-07", "2026-12-13", "2026-12-14", "2026-12-15"] {
            var entry = DiaryEntry(day: try XCTUnwrap(DiaryDay.date(key)))
            entry.text = "Saved \(key)"
            entries.append(try DiaryDraft(entry).commit(in: db))
        }
        let data = DiaryTimeline(day: day, now: now, tasks: [finished, later],
                                 focus: [session, ongoing, rest], briefings: [brief],
                                 reflections: [reflection], entries: entries)
        XCTAssertEqual(data.happened.map(\.kind), [.focus, .completed, .highlight])
        XCTAssertEqual(data.happened.first?.duration, "12 min")
        XCTAssertEqual(data.planned.map(\.kind), [.intention, .planned, .nextStep])
        XCTAssertEqual(data.planned[1].time, "12:00")
        XCTAssertEqual(data.earlier.map(\.dayKey), ["2025-12-14", "2026-12-07", "2026-12-13"])
        let empty = DiaryTimeline(day: day, now: now)
        XCTAssertTrue(empty.all.isEmpty)
        XCTAssertFalse(DiarySuggestion.local(dayKey: data.dayKey, sources: []).isEmpty)
    }

    func testEarlierWorkNeedsARealConnection() throws {
        let group = Project(name: "First")
        var now = WorkItem(title: "Draw")
        now.projectID = group.id
        now.day = day
        var earlier = WorkItem(title: "Different name")
        earlier.projectID = group.id
        earlier.completedAt = day.addingTimeInterval(-300)
        var coincidental = WorkItem(title: "Draw")
        coincidental.completedAt = day.addingTimeInterval(-100)
        let work = [now, earlier, coincidental]
        XCTAssertTrue(DiaryTimeline(day: day, now: day, tasks: work).earlier.isEmpty)
        let linked = DiaryTimeline(day: day, now: day, tasks: work, projects: [group])
        XCTAssertEqual(linked.earlier.map(\.link.sourceID), [earlier.id])
        XCTAssertEqual(linked.earlier.first?.reason, "Same project")
    }

    func testMomentBoundariesAndDrift() throws {
        let db = try store()
        var task = WorkItem(title: String(repeating: "👩🏽‍💻", count: 600))
        task.day = day
        try db.save(task)
        let moment = try XCTUnwrap(DiaryMoment(task: task))
        XCTAssertTrue(moment.shortened)
        XCTAssertLessThanOrEqual(moment.text.utf8.count, 2_503)
        XCTAssertTrue(try moment.matchesCurrent(in: db))
        task.notes = "Additional context outside the visible record"
        try db.save(task)
        XCTAssertTrue(try moment.matchesCurrent(in: db))
        task.title += "!"
        try db.save(task)
        XCTAssertFalse(try moment.matchesCurrent(in: db))
        task.completedAt = day
        try db.save(task)
        XCTAssertFalse(try moment.matchesCurrent(in: db))
        var entry = DiaryEntry(day: day)
        try entry.append("Before", sources: [moment.link])
        try entry.append("After", sources: [moment.link])
        XCTAssertEqual(entry.text, "Before\n\nAfter")
        XCTAssertEqual(entry.links.count, 1)
        XCTAssertThrowsError(try entry.append(" ", sources: []))
    }

    func testDiaryArchiveMustBeChosenAndCannotReplaceADay() throws {
        let db = try store()
        var task = WorkItem(title: "Proof reading")
        task.day = day
        try db.save(task)
        let moment = try XCTUnwrap(DiaryMoment(task: task))
        var page = DiaryEntry(day: day)
        try page.append("매일 한 줄", sources: [moment.link])
        let saved = try DiaryDraft(page).commit(in: db)
        var draft = DiaryDraft(saved)
        draft.entry.text = "Unpublished words"
        _ = try draft.checkpoint(in: db)
        XCTAssertFalse(String(decoding: try ArchiveIO.export(.json, from: db), as: UTF8.self).contains(saved.text))
        let export = try ArchiveIO.workspace(in: db)
        XCTAssertEqual(export.missingSections(in: [.diary]), [.tasks])
        let data = try export.data(sections: [.diary])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(draft.entry.text))
        let restored = try store()
        let review = try ArchiveIO.preview(data, format: .json, in: restored)
        _ = try review.merge(sections: [.diary])
        XCTAssertEqual(try restored.all(DiaryEntry.self), [saved])
        XCTAssertTrue(try restored.all(DiaryDraft.self).isEmpty)
        var edit = DiaryDraft(saved)
        edit.entry.text = "Latest"
        _ = try edit.commit(in: restored)
        let repeatImport = try ArchiveIO.preview(data, format: .json, in: restored)
        XCTAssertEqual(repeatImport.conflicts.count, 1)
        XCTAssertEqual(repeatImport.conflicts.first?.title, "2026-12-14")
        let copy = db.url.deletingLastPathComponent().appendingPathComponent("backup.sqlite")
        try db.backup(to: copy)
        let recovered = try store()
        let check = try ArchiveIO.preview(file: copy, format: .sqlite, in: recovered)
        _ = try check.merge(sections: [.diary])
        XCTAssertEqual(try recovered.all(DiaryEntry.self), [saved])
    }
}
