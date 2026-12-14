import XCTest
@testable import DaymarkCore

final class TriageTests: XCTestCase {
    private func database() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("Review.sqlite"))
    }

    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_780_345_678)) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    func testQueueOverdueFirstDeduplicatesAndScopesToProject() {
        let project = UUID()
        var inbox = WorkItem(title: "High priority")
        inbox.projectID = project
        inbox.priority = 3
        var late = WorkItem(title: "Missed plan")
        late.day = day(-1)
        var both = WorkItem(title: "Inbox past deadline")
        both.projectID = project
        both.deadline = day(-1)
        var futureWithMiss = WorkItem(title: "Missed deadline")
        futureWithMiss.day = day(1)
        futureWithMiss.deadline = day(-2)
        let low = WorkItem(title: "No priority")
        var done = WorkItem(title: "Closed")
        done.completedAt = today
        var planned = WorkItem(title: "Today")
        planned.day = today
        planned.deadline = today
        let mixed = [done, low, inbox, both, planned, late, futureWithMiss, both]
        XCTAssertEqual(Triage.queue(mixed, today: today), [futureWithMiss, both, late, inbox, low])
        XCTAssertEqual(Triage.queue(mixed, projectID: project, today: today), [both, inbox])
    }

    func testSchedulePreservesDeadlineUnlessMovedAndRestoresTimeBlock() throws {
        let db = try database()
        let service = Triage(database: db)
        var task = WorkItem(title: "Prepare slides")
        task.day = day(-2)
        task.deadline = day(-1)
        task.minute = 540
        task.reminder = 5
        task.createdAt = today
        let project = Project(name: "Demo day")
        try db.save(project)
        try db.storeTask(task)
        XCTAssertThrowsError(try service.decide(.schedule(day(-1)), on: task, projectID: project.id, now: today))
        let receipt = try service.decide(.schedule(day(2)), on: task, projectID: project.id, now: today)
        XCTAssertEqual(receipt.after.day, day(2))
        XCTAssertEqual(receipt.after.deadline, task.deadline)
        XCTAssertEqual(receipt.after.projectID, project.id)
        XCTAssertNil(receipt.after.minute)
        XCTAssertEqual(receipt.after.reminder, 5)
        XCTAssertEqual(Reminder.queue([receipt.after], after: today), [])
        try service.undo(receipt)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), task)
        let moved = try service.decide(.schedule(today, moveDeadline: true), on: task, projectID: nil, now: today)
        XCTAssertEqual(moved.after.deadline, today)
        XCTAssertEqual(Triage.queue([moved.after], today: today), [])
    }

    func testFileAndUndoCheckBothProjectsAndGuardConcurrentWrites() throws {
        let db = try database()
        let other = try Database(url: db.url)
        let service = Triage(database: db)
        let old = Project(name: "Old")
        var new = Project(name: "New")
        try db.save(old)
        var task = WorkItem(title: "Refile")
        task.projectID = old.id
        try db.storeTask(task)
        XCTAssertThrowsError(try service.decide(.file, on: task, projectID: old.id))
        XCTAssertThrowsError(try service.decide(.file, on: task, projectID: new.id))
        new.archived = true
        try other.save(new)
        XCTAssertThrowsError(try service.decide(.file, on: task, projectID: new.id))
        new.archived = false
        try other.save(new)
        let filed = try service.decide(.file, on: task, projectID: new.id)
        XCTAssertEqual(filed.after.projectID, new.id)
        XCTAssertNil(filed.after.day)
        XCTAssertThrowsError(try service.decide(.complete, on: task, projectID: nil))
        try other.delete(Project.self, id: old.id)
        XCTAssertThrowsError(try service.undo(filed))
        try other.save(old)
        var edited = filed.after
        edited.notes = "A concurrent update"
        try other.storeTask(edited)
        XCTAssertThrowsError(try service.undo(filed))
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), edited)
        try other.delete(WorkItem.self, id: task.id)
        XCTAssertThrowsError(try service.decide(.file, on: edited, projectID: nil))
        XCTAssertNil(try db.get(WorkItem.self, id: task.id))
    }

    func testRepeatUndoPreservesNewerWorkAndPreexistingSuccessors() throws {
        let db = try database()
        let service = Triage(database: db)
        var task = WorkItem(title: "Weekly demo")
        task.repetition = .weekly
        task.day = day(-1)
        task.steps = [Step(title: "Share invite")]
        task.steps[0].isDone = true
        try db.storeTask(task)
        let completed = try service.decide(.complete, on: task, projectID: nil, now: today)
        let fresh = try XCTUnwrap(completed.spawned)
        XCTAssertEqual(fresh.day, day(6))
        XCTAssertEqual(fresh.steps.first?.isDone, false)
        XCTAssertEqual(completed.after.nextID, fresh.id)
        var linked = Note(title: "Notes for next week")
        linked.taskID = fresh.id
        try db.save(linked)
        XCTAssertThrowsError(try service.undo(completed))
        try db.delete(Note.self, id: linked.id)
        var edited = fresh
        edited.title = "Special demo"
        try db.storeTask(edited)
        XCTAssertThrowsError(try service.undo(completed))
        XCTAssertEqual(try db.get(WorkItem.self, id: fresh.id), edited)
        try db.storeTask(fresh)
        try service.undo(completed)
        XCTAssertEqual(try db.all(WorkItem.self), [completed.before])
        XCTAssertThrowsError(try service.undo(completed))
        _ = try db.setCompleted(task.id, done: true, at: today)
        let reopened = try db.setCompleted(task.id, done: false, at: today)
        let again = try service.decide(.complete, on: reopened, projectID: nil, now: today)
        XCTAssertNil(again.spawned)
        try service.undo(again)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testTemplateResetsIdentityStateAndAutomationWhileKeepingContent() throws {
        var task = WorkItem(title: "  Check data  ")
        task.projectID = UUID()
        task.steps = [Step(title: " Review tables "), Step(title: "  ")]
        task.steps[0].isDone = true
        task.duration = 75
        task.notes = "Place the summary in the library."
        task.tags = [" Science ", "science", "briefing", ""]
        task.priority = 2
        task.repetition = .monthly
        task.day = today
        task.deadline = day(2)
        task.minute = 590
        task.reminder = 15
        task.completedAt = today
        task.nextID = UUID()
        let draft = TriageTemplate(name: "  Reuse  ", tasks: [task, WorkItem(title: "Unscheduled")])
        let plan = try draft.validated()
        XCTAssertEqual(plan.name, "Reuse")
        let target = UUID()
        let first = try plan.preview(start: day(10), projectID: target)
        let second = try plan.preview(start: day(10), projectID: target)
        XCTAssertNotEqual(first[0].id, second[0].id)
        XCTAssertNotEqual(first[0].id, task.id)
        XCTAssertNotEqual(first[0].steps[0].id, task.steps[0].id)
        XCTAssertNotEqual(first[0].steps[0].id, second[0].steps[0].id)
        XCTAssertEqual(first[0].steps.map(\.title), ["Review tables"])
        XCTAssertFalse(first[0].steps[0].isDone)
        XCTAssertEqual(first[0].projectID, target)
        XCTAssertEqual(first[0].title, "Check data")
        XCTAssertEqual(first[0].tags, ["Science", "briefing"])
        XCTAssertEqual(first[0].duration, 75)
        XCTAssertEqual(first[0].priority, 2)
        XCTAssertEqual(first[0].notes, task.notes)
        XCTAssertEqual(first[0].day, day(10))
        XCTAssertEqual(first[0].deadline, day(12))
        XCTAssertNil(first[1].day)
        XCTAssertNil(first[0].completedAt)
        XCTAssertNil(first[0].minute)
        XCTAssertNil(first[0].reminder)
        XCTAssertNil(first[0].nextID)
        XCTAssertEqual(first[0].repetition, .never)
    }

    func testRelativeDatesUseCalendarDaysAcrossDSTAndTimeZones() throws {
        for zone in ["America/Los_Angeles", "Asia/Seoul"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let anchor = try XCTUnwrap(TaskCapture.date("2026-03-07", calendar: cal))
            let later = try XCTUnwrap(TaskCapture.date("2026-03-09", calendar: cal))
            let start = try XCTUnwrap(TaskCapture.date("2026-10-31", calendar: cal))
            let end = try XCTUnwrap(TaskCapture.date("2026-11-02", calendar: cal))
            var one = WorkItem(title: "Wrap")
            one.day = later
            var two = WorkItem(title: "Unscheduled with due date")
            two.deadline = anchor
            let draft = TriageTemplate(name: "Days", tasks: [one, two], calendar: cal)
            XCTAssertEqual(draft.rows[0].dayOffset, 2)
            XCTAssertEqual(draft.rows[1].deadlineOffset, 0)
            let preview = try draft.preview(start: start.addingTimeInterval(7800), calendar: cal)
            XCTAssertEqual(preview[0].day, end)
            XCTAssertEqual(preview[1].deadline, start)
            XCTAssertNil(preview[1].day)
        }
    }

    func testInvalidPlansAndTargetsRollbackProjectAndTasks() throws {
        let db = try database()
        let service = Triage(database: db)
        let row = TriageRow("Prepare", dayOffset: 1)
        var invalid = TriageRow("Send", dayOffset: 3)
        invalid.deadlineOffset = 2
        let invalidPlan = TriageTemplate(name: "Test", rows: [row, invalid])
        XCTAssertThrowsError(try service.create(invalidPlan, start: today, destination: .newProject("Rollback")))
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertThrowsError(try TriageTemplate(name: "", rows: [row]).validated())
        XCTAssertThrowsError(try TriageTemplate(name: "Empty", rows: []).validated())
        XCTAssertThrowsError(try TriageTemplate(name: "Repeated", rows: [row, row]).validated())
        XCTAssertThrowsError(try TriageTemplate(name: "Too many", rows: (0...TriageTemplate.maxRows).map { TriageRow("\($0)") }).validated())
        XCTAssertThrowsError(try TriageRow("   ").validated())
        XCTAssertThrowsError(try TriageRow("Invalid", duration: 0).validated())
        XCTAssertThrowsError(try TriageRow("Invalid", dayOffset: Int.max).validated())
        XCTAssertThrowsError(try TriageRow("Invalid", dayOffset: -1).validated())
        let plan = TriageTemplate(name: "Valid", rows: [row])
        let lastDay = try XCTUnwrap(TaskCapture.date("9999-12-31", calendar: calendar))
        XCTAssertThrowsError(try service.create(plan, start: lastDay, destination: .newProject("Invalid dates")))
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        XCTAssertThrowsError(try service.create(plan, start: today, destination: .existing(UUID())))
        XCTAssertThrowsError(try service.create(plan, start: today, destination: .newProject("  ")))
        let existing = Project(name: "Demo")
        try db.save(existing)
        XCTAssertThrowsError(try service.create(plan, start: today, destination: .newProject(" demo ")))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }

    func testSavingAndApplyingADraftAreIndependentAndEditsGuarded() throws {
        let db = try database()
        let service = Triage(database: db)
        let initial = try service.saveTemplate(TriageTemplate(name: "Plan", rows: [TriageRow("Prepare")]))
        XCTAssertThrowsError(try service.saveTemplate(initial))
        var copy = initial
        copy.rows[0].title = "Make slides"
        let created = try service.create(copy, start: today, destination: .unassigned)
        XCTAssertEqual(try db.all(TriageTemplate.self), [initial])
        XCTAssertEqual(created.tasks[0].title, "Make slides")
        XCTAssertNil(created.newProject)
        let updated = try service.saveTemplate(copy, replacing: initial)
        XCTAssertThrowsError(try service.saveTemplate(initial, replacing: initial))
        XCTAssertThrowsError(try service.deleteTemplate(initial))
        try service.deleteTemplate(updated)
        XCTAssertEqual(try db.all(WorkItem.self).map(\.title), ["Make slides"])
        try service.undo(created)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try db.all(TriageTemplate.self).isEmpty)
    }

    func testCreationUndoRejectsEditsProjectGrowthAndLinksAsAUnit() throws {
        let db = try database()
        let service = Triage(database: db)
        let plan = TriageTemplate(name: "Launch", rows: [TriageRow("Review"), TriageRow("Publish")])
        let result = try service.create(plan, start: today, destination: .newProject("  Demo  "))
        let project = try XCTUnwrap(result.newProject)
        XCTAssertEqual(project.name, "Demo")
        XCTAssertTrue(result.tasks.allSatisfy { $0.projectID == project.id })
        XCTAssertEqual(try db.all(WorkItem.self).map(\.title), ["Review", "Publish"])
        var extra = WorkItem(title: "Follow up")
        extra.projectID = project.id
        try db.storeTask(extra)
        XCTAssertThrowsError(try service.undo(result))
        XCTAssertEqual(try db.all(WorkItem.self).count, 3)
        try db.delete(WorkItem.self, id: extra.id)
        var note = Note(title: "Review notes")
        note.taskID = result.tasks[0].id
        try db.save(note)
        XCTAssertThrowsError(try service.undo(result))
        try db.delete(Note.self, id: note.id)
        var changed = result.tasks[1]
        changed.tags.append("urgent")
        try db.storeTask(changed)
        XCTAssertThrowsError(try service.undo(result))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        XCTAssertEqual(try db.all(Project.self).count, 1)
        try db.storeTask(result.tasks[1])
        try service.undo(result)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        let existing = Project(name: "Already here")
        try db.save(existing)
        let reuse = try service.create(plan, start: today, destination: .existing(existing.id))
        try service.undo(reuse)
        XCTAssertEqual(try db.all(Project.self).map(\.id), [existing.id])
    }

    func testUndoPreservesProjectMetadataAndTaskLinksFromLocalDigests() throws {
        let db = try database()
        let service = Triage(database: db)
        let plan = TriageTemplate(name: "Review", rows: [TriageRow("Read", dayOffset: 0)])
        let created = try service.create(plan, start: today, destination: .newProject("Readings"))
        let original = try XCTUnwrap(created.newProject)
        var updated = original
        updated.details = "Next semester"
        try db.save(updated)
        XCTAssertThrowsError(try service.undo(created))
        XCTAssertEqual(try db.all(Project.self).first?.details, "Next semester")
        try db.save(original)
        var routine = Routine(title: "Morning", action: .dayPlan, schedule: .daily(minute: 510))
        routine.timeZoneID = calendar.timeZone.identifier
        let digest = RoutineDigest.tasks(routine, items: created.tasks, at: today)
        let note = try XCTUnwrap(digest.note)
        try db.save(note)
        XCTAssertThrowsError(try service.undo(created))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        try db.delete(Note.self, id: note.id)
        try service.undo(created)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }
}
