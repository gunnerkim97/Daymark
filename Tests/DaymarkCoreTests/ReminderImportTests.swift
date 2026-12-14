import XCTest
@testable import DaymarkCore

final class ReminderImportTests: XCTestCase {
    private func workspace() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("test.sqlite"))
    }

    private func pending(_ id: String, title: String = "Print the proof") throws -> ReminderCandidate {
        try ReminderCandidate(identifier: id, title: title,
                              due: DateComponents(year: 2027, month: 4, day: 8, hour: 14, minute: 15),
                              priority: 1, repeats: true)
    }

    func testReminderTimeZonesPreserveFloatingDaysAndConvertTimedItems() throws {
        let korea = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let west = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var local = Calendar(identifier: .gregorian)
        local.timeZone = west
        var due = DateComponents(timeZone: korea, year: 2027, month: 4, day: 8)
        let day = try ReminderCandidate(identifier: "a", title: "", due: due, timeZone: west)
        XCTAssertEqual(day.day, TaskCapture.date("2027-04-08", calendar: local))
        XCTAssertNil(day.minute)
        due.hour = 1
        due.minute = 35
        let timed = try ReminderCandidate(identifier: "b", title: "Timed", due: due, timeZone: west)
        XCTAssertEqual(timed.day, TaskCapture.date("2027-04-07", calendar: local))
        XCTAssertEqual(timed.minute, 9 * 60 + 35)
        due.timeZone = nil
        let floating = try ReminderCandidate(identifier: "c", title: "Floating", due: due, timeZone: west)
        XCTAssertEqual(floating.day, day.day)
        XCTAssertEqual(floating.minute, 95)
        let gap = try ReminderCandidate(identifier: "d", title: "Gap",
            due: DateComponents(year: 2027, month: 3, day: 14, hour: 2, minute: 20), timeZone: west)
        XCTAssertNil(gap.day)
        XCTAssertTrue(gap.dateIssue)
        let invalid = try ReminderCandidate(identifier: "e", title: "Date", due: DateComponents(year: 2027, month: 2, day: 31))
        XCTAssertTrue(invalid.dateIssue)
        XCTAssertNil(invalid.day)
        XCTAssertFalse(try ReminderCandidate(identifier: "f", title: "Empty").dateIssue)
    }

    func testReminderPriorityAndLiteralTitleConversion() throws {
        let values = try (0...10).map { try ReminderCandidate(identifier: "\($0)", title: "Test", priority: $0) }
        XCTAssertEqual(values.map(\.priority), [0, 3, 3, 3, 3, 2, 1, 1, 1, 1, 0])
        XCTAssertThrowsError(try ReminderCandidate(identifier: "", title: "Missing identifier"))
        let db = try workspace()
        let service = ReminderImport(database: db)
        let project = Project(name: "Print desk")
        try db.save(project)
        let candidate = try pending("raw-string-must-never-be-saved", title: "  내일 !! 15m #red +Book  ")
        let source = [candidate]
        let review = try service.preview(source)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        for timing in ReminderImport.Timing.allCases {
            let result = try service.apply(review, selected: [candidate.id], current: source, timing: timing, project: project)
            let task = try XCTUnwrap(db.get(WorkItem.self, id: candidate.id))
            XCTAssertEqual(task.title, "내일 !! 15m #red +Book")
            XCTAssertEqual(task.projectID, project.id)
            XCTAssertEqual(task.day, timing == .planned ? candidate.day : nil)
            XCTAssertEqual(task.deadline, timing == .deadline ? candidate.day : nil)
            XCTAssertNil(task.minute)
            XCTAssertEqual(task.priority, 3)
            XCTAssertNil(task.reminder)
            XCTAssertTrue(task.tags.isEmpty && task.notes.isEmpty)
            XCTAssertEqual(task.repetition, .never)
            XCTAssertEqual(task.duration, 30)
            XCTAssertFalse(CalendarBusySpan.isBlock(task.id))
            XCTAssertFalse(String(decoding: try ArchiveIO.workspace(in: db).data(), as: UTF8.self)
                .contains("raw-string-must-never-be-saved"))
            try Triage(database: db).undo(result)
            XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        }
    }

    func testReminderReplayAfterEditsAndCompletionCannotOverwriteWork() throws {
        let db = try workspace(), service = ReminderImport(database: db)
        let a = try pending("a"), b = try pending("b", title: "New task")
        let source = [a, b]
        let review = try service.preview(source)
        let receipt = try service.apply(review, selected: [a.id], current: source, timing: .planned, project: nil)
        let other = try Database(url: db.url)
        var changed = try XCTUnwrap(other.get(WorkItem.self, id: a.id))
        changed.completedAt = TaskCapture.date("2027-04-08")
        changed.title = "Later edit"
        try other.storeTask(changed)
        XCTAssertThrowsError(try service.apply(review, selected: [a.id, b.id], current: source, timing: .planned, project: nil))
        let renamed = try pending("a", title: "A renamed reminder")
        let next = try ReminderImport(database: other).preview([renamed])
        XCTAssertEqual(next.rows.first?.match, .copied)
        XCTAssertThrowsError(try service.apply(next, selected: [a.id], current: [renamed], timing: .omit, project: nil))
        XCTAssertThrowsError(try Triage(database: db).undo(receipt))
        XCTAssertEqual(try db.all(WorkItem.self), [changed])
    }

    func testReminderStaleInputsAndRefreshRespectExplicitSelection() throws {
        let db = try workspace(), service = ReminderImport(database: db)
        let a = try pending("a"), b = try pending("b", title: "Check the masthead")
        let source = [a, b]
        let selected: Set<UUID> = [a.id, b.id]
        let review = try service.preview(source)
        let edited = try pending("a", title: "New title")
        XCTAssertThrowsError(try service.apply(review, selected: selected, current: [a], timing: .planned, project: nil))
        XCTAssertThrowsError(try service.apply(review, selected: selected, current: [edited, b], timing: .planned, project: nil))
        XCTAssertEqual(try service.preview([edited, b]).preserving(selected, from: review), [b.id])
        let c = try pending("c", title: "Check the amount")
        XCTAssertEqual(try service.preview([a,b,c]).preserving([a.id], from: review), [a.id])
        var project = Project(name: "Design")
        try db.save(project)
        let stale = project
        project.name = "Different project"
        try db.save(project)
        XCTAssertThrowsError(try service.apply(review, selected: selected, current: source, timing: .planned, project: stale))
        project.archived = true
        try db.save(project)
        XCTAssertThrowsError(try service.apply(review, selected: selected, current: source, timing: .planned, project: project))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        let match = WorkItem(title: " ＰRINT  the   proof ")
        try db.storeTask(match)
        XCTAssertThrowsError(try service.apply(review, selected: selected, current: source, timing: .planned, project: nil))
        let refreshed = try service.preview(source)
        XCTAssertEqual(refreshed.preserving(selected, from: review), [b.id])
        let row = try XCTUnwrap(refreshed.rows.first(where: { $0.id == a.id }))
        XCTAssertEqual(row.match, .sameTitle)
        XCTAssertFalse(row.suggested)
        XCTAssertTrue(row.canCopy)
        try service.apply(refreshed, selected: [a.id], current: source, timing: .omit, project: nil)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testReminderBulkSelectionAvoidsAmbiguousOrInvalidEntries() throws {
        let db = try workspace(), service = ReminderImport(database: db)
        let a = try pending("1"), b = try pending("2")
        let blank = try ReminderCandidate(identifier: "3", title: "\n   ")
        let huge = try ReminderCandidate(identifier: "4", title: String(repeating: "A", count: 8_193))
        let invalid = try ReminderCandidate(identifier: "5", title: "Check date", due: DateComponents(year: 2000))
        let source = [a, b, blank, huge, invalid]
        let review = try service.preview(source)
        XCTAssertEqual(review.rows.filter { $0.match == .repeatedTitle }.count, 2)
        XCTAssertEqual(review.rows.filter { $0.match == .invalid }.count, 2)
        XCTAssertTrue(review.rows.allSatisfy { !$0.suggested })
        XCTAssertThrowsError(try service.preview([a, a]))
        for ids: Set<UUID> in [[], [blank.id], [huge.id], [a.id, UUID()]] {
            XCTAssertThrowsError(try service.apply(review, selected: ids, current: source, timing: .deadline, project: nil))
        }
        let many = try (0...ReminderImport.selectionLimit).map { try pending("id\($0)", title: "Title \($0)") }
        XCTAssertThrowsError(try service.apply(service.preview(many), selected: Set(many.map(\.id)), current: many,
                                               timing: .deadline, project: nil))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }

    func testReminderUndoChecksNewLinksAndKeepsWholeGroup() throws {
        let db = try workspace(), service = ReminderImport(database: db)
        let a = try pending("a"), b = try pending("b", title: "Read report")
        let source = [a,b]
        let receipt = try service.apply(service.preview(source), selected: [a.id,b.id], current: source,
                                        timing: .planned, project: nil)
        var note = Note(title: "New link")
        note.taskID = b.id
        try db.save(note)
        XCTAssertThrowsError(try Triage(database: db).undo(receipt))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        try db.delete(WorkItem.self, id: b.id)
        XCTAssertThrowsError(try service.apply(service.preview(source), selected: [b.id], current: source,
                                               timing: .planned, project: nil))
        XCTAssertNil(try db.get(WorkItem.self, id: b.id))
    }

    func testReminderDuplicateComparisonGuardsChangesToExistingMatches() throws {
        let db = try workspace(), service = ReminderImport(database: db)
        let other = try Database(url: db.url)
        let a = try pending("id")
        var task = WorkItem(title: a.title)
        task.day = TaskCapture.date("2027-04-19")
        try db.storeTask(task)
        let first = try service.preview([a])
        XCTAssertEqual(first.rows.first?.existing.map(\.id), [task.id])
        task.day = nil
        try other.storeTask(task)
        XCTAssertThrowsError(try service.apply(first, selected: [a.id], current: [a], timing: .planned, project: nil))
        let next = try service.preview([a])
        XCTAssertTrue(next.preserving([a.id], from: first).isEmpty)
        try service.apply(next, selected: [a.id], current: [a], timing: .planned, project: nil)
        var copied = try XCTUnwrap(other.get(WorkItem.self, id: a.id))
        copied.title = "Latest task name"
        try other.storeTask(copied)
        let prior = try service.preview([a])
        XCTAssertEqual(prior.rows.first?.existing.map(\.title), [copied.title])
    }

    func testReminderConcurrentAttemptsCreateOnlyOneCopy() async throws {
        let db = try workspace()
        let left = ReminderImport(database: db)
        let right = ReminderImport(database: try Database(url: db.url))
        let a = try pending("shared")
        let review = try left.preview([a])
        let saved = await withTaskGroup(of: Int.self, returning: Int.self) { group in
            for service in [left,right] {
                group.addTask {
                    let result = try? service.apply(review, selected: [a.id], current: [a], timing: .deadline, project: nil)
                    return result?.tasks.count ?? 0
                }
            }
            var sum = 0
            for await count in group { sum += count }
            return sum
        }
        XCTAssertEqual(saved, 1)
        XCTAssertEqual(try db.all(WorkItem.self).map(\.id), [a.id])
    }
}
