import XCTest
@testable import DaymarkCore

final class BatchCaptureTests: XCTestCase {
    private func database() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("Batch.sqlite"))
    }

    func testMarkdownAndKoreanShortcutsStayInSourceOrder() throws {
        let db = try database()
        let service = BatchCapture(database: db)
        let project = Project(name: "현장")
        let fallback = Project(name: "Home")
        try db.save(project)
        try db.save(fallback)
        let text = "- [ ] 인터뷰 정리 tomorrow 9:20 45m #원고 +현장 !!\r\n\t* [X] 목소리 확인\r\n" +
                   "\t    - [ ] 내일 #literal 20m\r\n\r\n2) Choose a photograph\r\n• Book a table"
        let plan = try service.preview(text, projectID: fallback.id)
        XCTAssertEqual(plan.rows.map(\.line), [1, 5, 6])
        XCTAssertEqual(plan.rows.map(\.projectID), [project.id, fallback.id, fallback.id])
        let task = plan.rows[0]
        XCTAssertEqual(task.title, "인터뷰 정리")
        XCTAssertEqual(task.priority, 2)
        XCTAssertEqual(task.minute, 560)
        XCTAssertEqual(task.duration, 45)
        XCTAssertEqual(task.tags, ["원고"])
        XCTAssertTrue(task.parsed)
        XCTAssertEqual(task.steps.map(\.title), ["목소리 확인", "내일 #literal 20m"])
        XCTAssertEqual(task.steps.map(\.isDone), [true, false])
        let encoded = try Database.encoder().encode(plan.rows)
        XCTAssertEqual(try Database.encoder().encode(service.preview(text, projectID: fallback.id).rows), encoded)
        let receipt = try service.apply(plan)
        let stored = try db.all(WorkItem.self)
        XCTAssertEqual(stored.map(\.title), ["인터뷰 정리", "Choose a photograph", "Book a table"])
        XCTAssertEqual(receipt.tasks.map(\.id), stored.map(\.id))
        XCTAssertEqual(stored.first?.day, task.day)
        XCTAssertEqual(stored.first?.steps.map(\.isDone), [true, false])
        try Triage(database: db).undo(receipt)
        XCTAssertEqual(try db.all(WorkItem.self), [])
        XCTAssertEqual(try db.all(Project.self).count, 2)
    }

    func testCheckedAndMatchingTaskPolicies() throws {
        let db = try database()
        let service = BatchCapture(database: db)
        let existing = WorkItem(title: "TAKE    Notes")
        try db.save(existing)
        var previous = WorkItem(title: "Publish")
        previous.completedAt = Date()
        try db.save(previous)
        let plan = try service.preview("""
        [x] Already sent
        - [ ] Already sent
        * already  SENT
        3. take notes
        take notes 12:15
        Publish
        """)
        XCTAssertEqual(plan.rows.map(\.selected), [false, true, false, false, true, true])
        XCTAssertEqual(plan.rows[2].duplicate, "Matches line 2")
        XCTAssertEqual(plan.rows[3].matches, 1)
        XCTAssertThrowsError(try service.apply(plan, lines: []))
        XCTAssertThrowsError(try service.apply(plan, lines: [1, 7]))
        let receipt = try service.apply(plan, lines: [1, 4])
        XCTAssertEqual(receipt.tasks.map(\.title), ["Already sent", "take notes"])
        XCTAssertTrue(receipt.tasks.allSatisfy { !$0.isDone })
        XCTAssertThrowsError(try service.apply(plan, lines: [1, 4]))
        XCTAssertEqual(try db.all(WorkItem.self).count, 4)
        XCTAssertEqual(try db.get(WorkItem.self, id: existing.id)?.title, "TAKE    Notes")
    }

    func testProjectAmbiguityAndIndividualCorrections() throws {
        let db = try database()
        let service = BatchCapture(database: db)
        let target = Project(name: "Layout")
        try db.save(target)
        try db.save(Project(name: "layout"))
        let plan = try service.preview("Send tomorrow +Layout\nEdit +Missing\nPublish")
        XCTAssertEqual(plan.rows.map(\.selected), [false, false, true])
        XCTAssertThrowsError(try service.apply(plan, lines: [1, 3]))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        let corrected = try plan.editing(line: 1, title: "Send tomorrow", shortcuts: true, projectID: target.id,
                                         checklist: "[x] Proof\n[ ] Send")
        let literal = try corrected.editing(line: 2, title: "Edit +Missing", shortcuts: false, projectID: nil)
        XCTAssertEqual(literal.rows.map(\.selected), [true, true, true])
        XCTAssertEqual(literal.rows[0].projectID, target.id)
        XCTAssertEqual(literal.rows[0].steps.map(\.isDone), [true, false])
        XCTAssertEqual(literal.rows[1].title, "Edit +Missing")
        XCTAssertTrue(try service.preview("☐ Read tomorrow", shortcuts: false).rows[0].day == nil)
        XCTAssertThrowsError(try plan.editing(line: 1, title: "  ", shortcuts: true, projectID: nil))
        XCTAssertThrowsError(try plan.editing(line: 9, title: "Unknown", shortcuts: true, projectID: nil))
        let outcome = try service.apply(literal)
        XCTAssertEqual(outcome.tasks.count, 3)
        XCTAssertEqual(try db.all(Project.self).count, 2)
    }

    func testEditingADuplicateRestoresTheOtherSuggestion() throws {
        let service = try BatchCapture(database: database())
        let plan = try service.preview("Proof the book\nProof the book")
        XCTAssertFalse(plan.rows[1].selected)
        let revised = try plan.editing(line: 1, title: "Proof tomorrow", shortcuts: true, projectID: nil)
        XCTAssertTrue(revised.rows[1].selected)
        XCTAssertNil(revised.rows[1].duplicate)
        // Editing line 1 can make a previously skipped line 2 eligible.
        // Keep its selection unchanged until the person opts into it.
        XCTAssertEqual(revised.preservingSelection([1], from: plan, editing: 1), [1])
        XCTAssertEqual(revised.preservingSelection([], from: plan, editing: 1), [])
        XCTAssertEqual(plan.preservingSelection([1, 2], from: revised, editing: 1), [1])
        let fixed = try plan.editing(line: 2, title: "A different task", shortcuts: true, projectID: nil)
        XCTAssertEqual(fixed.preservingSelection([1], from: plan, editing: 2), [1, 2])
    }

    func testConcurrentTaskAndProjectChangesRequireFreshReview() throws {
        let db = try database()
        let other = try Database(url: db.url)
        let service = BatchCapture(database: db)
        var project = Project(name: "Magazine")
        try db.save(project)
        let plan = try service.preview("Cover\nArticle", projectID: project.id)
        var conflict = WorkItem(title: "Article")
        conflict.projectID = project.id
        try other.storeTask(conflict)
        XCTAssertThrowsError(try service.apply(plan))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        let refreshed = try service.refresh(plan)
        XCTAssertFalse(refreshed.rows[1].selected)
        project.archived = true
        try other.save(project)
        XCTAssertThrowsError(try service.apply(refreshed))
        XCTAssertThrowsError(try service.preview("Article", projectID: project.id))
        XCTAssertTrue(try service.refresh(plan).rows.allSatisfy { $0.problem != nil })
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testUndoProtectsEveryTaskAfterNewLinksOrChanges() throws {
        let db = try database()
        let service = BatchCapture(database: db)
        let first = try service.apply(service.preview("Research\nInterview"))
        var note = Note(title: "Roundup")
        note.taskID = first.tasks[1].id
        try db.save(note)
        XCTAssertThrowsError(try Triage(database: db).undo(first))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        try db.delete(Note.self, id: note.id)
        var edited = first.tasks[1]
        edited.notes = "New information"
        try db.storeTask(edited)
        XCTAssertThrowsError(try Triage(database: db).undo(first))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testReviewDateChangesAndSkippedLocalClockTimes() throws {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let service = try BatchCapture(database: database())
        let now = try XCTUnwrap(TaskCapture.date("2027-03-13"))
        let today = try service.preview("Read tomorrow 02:30", now: now)
        XCTAssertTrue(today.rows[0].selected)
        XCTAssertThrowsError(try service.apply(today, now: now.addingTimeInterval(86_400)))
        let receipt = try service.apply(today, now: now)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let stored = try XCTUnwrap(service.database.get(WorkItem.self, id: receipt.tasks[0].id))
        XCTAssertEqual(stored.day, TaskCapture.date("2027-03-14"))
        let spring = try service.preview("Listen 2027-03-14 02:30")
        XCTAssertNotNil(spring.rows[0].problem)
        XCTAssertFalse(spring.rows[0].selected)
        XCTAssertThrowsError(try service.apply(spring, lines: [1]))
    }

    func testLimitsAndLiteralPunctuation() throws {
        let service = try BatchCapture(database: database())
        for invalid in ["", "\n  ", "- [x] ", "Bad\0line", String(repeating: "a", count: 8193),
                        String(repeating: "List\n", count: 201),
                        "Parent\n" + String(repeating: "  Step\n", count: 1_001)] {
            XCTAssertThrowsError(try service.preview(invalid))
        }
        let valid = try service.preview("3.14 metres\n[x](link)\n#tags\n+Project\n   ☐ Include this 20m")
        XCTAssertEqual(valid.rows.map(\.title), ["3.14 metres", "[x](link)", "#tags", "+Project"])
        XCTAssertEqual(valid.rows.last?.steps.first?.title, "Include this 20m")
    }
}
