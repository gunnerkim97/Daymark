import XCTest
@testable import DaymarkCore

final class RoadmapTests: XCTestCase {
    private func store() throws -> Database {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("Daymark-projects-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return try Database(url: path.appendingPathComponent("Workspace.sqlite"))
    }

    private func date(_ input: String) throws -> Date {
        try XCTUnwrap(TaskCapture.date(input, calendar: Calendar(identifier: .gregorian)))
    }

    func testPlansDeadlinesAndActualCompletionsStayDistinct() throws {
        let now = try date("2027-01-08"), future = try date("2027-01-09"), past = try date("2027-01-07")
        var project = Project(name: "Annual report")
        var archive = Project(name: "Earlier edition")
        archive.archived = true
        let empty = Project(name: "Next issue")
        var done = WorkItem(title: "Proof")
        done.projectID = project.id
        done.day = past
        done.deadline = past
        done.completedAt = now.addingTimeInterval(60)
        var late = WorkItem(title: "Recheck citations")
        late.projectID = project.id
        late.day = past
        late.deadline = future
        late.duration = 45
        var unplanned = WorkItem(title: "Contact author")
        unplanned.projectID = project.id
        unplanned.deadline = now
        var unscheduled = WorkItem(title: "Sketch a cover")
        unscheduled.projectID = project.id
        var moved = WorkItem(title: "Press")
        moved.projectID = project.id
        moved.day = future
        moved.deadline = now
        var detached = WorkItem(title: "Errand")
        detached.day = now
        var hidden = WorkItem(title: "File")
        hidden.projectID = archive.id
        hidden.day = past
        let checkpoint = RoadmapMilestone(title: "Approval", day: now, taskID: moved.id)
        project.milestones = [checkpoint]
        let index = RoadmapIndex(projects: [empty, project, archive], tasks: [done, late, unplanned, unscheduled, moved, detached, hidden], now: now)
        XCTAssertEqual(index.projects.map(\.id), [empty.id, project.id])
        XCTAssertTrue(index.projects[0].day(now).isEmpty)
        let row = index.projects[1]
        XCTAssertEqual(row.tasks.count, 5)
        XCTAssertEqual(row.unscheduled.count, 2)
        XCTAssertEqual(row.unscheduledMinutes, 60)
        XCTAssertEqual(row.remainingMinutes, 135)
        XCTAssertEqual(row.overdue, [late])
        XCTAssertEqual(row.day(past).planned, [late])
        XCTAssertEqual(row.day(past).minutes, 45)
        XCTAssertTrue(row.day(past).completed.isEmpty)
        XCTAssertTrue(row.day(now).planned.isEmpty)
        XCTAssertEqual(row.day(now).completed, [done])
        XCTAssertEqual(row.day(now).deadlines.count, 2)
        XCTAssertEqual(row.day(now).milestones, [checkpoint])
        XCTAssertEqual(row.day(future).planned, [moved])
        XCTAssertEqual(row.day(future).deadlines, [late])
        XCTAssertEqual(row.issue(for: checkpoint), .taskAfterMilestone)
        XCTAssertEqual(row.issue(for: moved), .planAfterDeadline)
        XCTAssertEqual(row.issue(for: late), .plannedDayPassed)
        XCTAssertEqual(row.issue(for: unplanned), .deadlineUnscheduled)
        XCTAssertNil(row.issue(for: done))
        XCTAssertNil(row.issue(for: unscheduled))
        XCTAssertEqual(row.attention.count, 4)
        XCTAssertEqual(row.keyDates.count, 4)
        XCTAssertEqual(row.keyDates.first?.title, "Approval")
    }

    func testEndedFocusFollowsCurrentTaskMembershipAndRoundsAfterAdding() throws {
        let now = try date("2027-01-08")
        let a = Project(name: "A"), b = Project(name: "B")
        var task = WorkItem(title: "Select images")
        task.projectID = a.id
        var first = FocusSession(task: task, minutes: 5, now: now)
        var second = FocusSession(task: task, minutes: 5, now: now)
        var paused = FocusSession(task: task, minutes: 5, now: now)
        var detached = FocusSession(minutes: 5, now: now)
        first.finish(at: now.addingTimeInterval(38))
        second.finish(at: now.addingTimeInterval(23))
        paused.pause(at: now.addingTimeInterval(60))
        detached.finish(at: now.addingTimeInterval(60))
        task.projectID = b.id
        let index = RoadmapIndex(projects: [a, b], tasks: [task], sessions: [first, second, paused, detached], now: now)
        XCTAssertEqual(index.projects.map(\.focusMinutes), [0, 1])
    }

    func testMilestoneChangesPreserveTaskDateAndCompletion() throws {
        let db = try store(), now = try date("2027-02-01"), later = try date("2027-02-21")
        let service = RoadmapService(database: db)
        var project = Project(name: "Catalogue")
        var task = WorkItem(title: "Edit cover")
        task.projectID = project.id
        task.day = later
        task.deadline = later
        task.minute = 550
        task.repetition = .weekly
        try db.save(project)
        try db.storeTask(task)
        let initial = try db.get(WorkItem.self, id: task.id)
        let value = RoadmapMilestone(title: "  Final proof  ", day: later, taskID: task.id)
        project = try service.save(value, in: project, reviewedTask: task)
        let saved = try XCTUnwrap(project.milestones?.first)
        XCTAssertEqual(saved.title, "Final proof")
        var moved = saved
        moved.day = now.addingTimeInterval(7000)
        project = try service.save(moved, in: project, replacing: saved)
        let checkpoint = try XCTUnwrap(project.milestones?.first)
        XCTAssertEqual(checkpoint.day, now)
        project = try service.setCompleted(checkpoint, in: project, done: true, at: later)
        let finished = try XCTUnwrap(project.milestones?.first)
        let row = RoadmapIndex(projects: [project], tasks: [task], now: now).projects[0]
        XCTAssertEqual(row.keyDates.count, 1)
        XCTAssertNil(row.issue(for: finished))
        XCTAssertEqual(finished.completedAt, later)
        project = try service.setCompleted(finished, in: project, done: false)
        project = try service.remove(checkpoint, from: project)
        XCTAssertNil(project.milestones)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), initial)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testStaleProjectsMovedTasksAndBrokenLinks() throws {
        let db = try store(), other = try Database(url: db.url)
        let now = try date("2027-02-01"), later = try date("2027-02-21")
        let service = RoadmapService(database: db)
        let project = Project(name: "Catalogue")
        try db.save(project)
        var task = WorkItem(title: "Edit cover")
        task.projectID = project.id
        task.day = later
        try db.storeTask(task)
        let value = RoadmapMilestone(title: "Print", day: later, taskID: task.id)
        let saved = try service.save(value, in: project)
        let replacement = RoadmapMilestone(title: "Pickup", day: later)
        XCTAssertThrowsError(try service.save(replacement, in: project))
        XCTAssertThrowsError(try service.remove(value, from: project))
        XCTAssertThrowsError(try service.setCompleted(value, in: project, done: true))
        XCTAssertThrowsError(try service.save(replacement, in: saved, replacing: value))
        XCTAssertThrowsError(try service.save(value, in: saved))
        var moved = task
        moved.day = now
        try other.storeTask(moved)
        XCTAssertThrowsError(try service.save(value, in: saved, replacing: value, reviewedTask: task))
        moved.projectID = nil
        try other.storeTask(moved)
        XCTAssertThrowsError(try service.save(value, in: saved, replacing: value))
        let row = RoadmapIndex(projects: [saved], tasks: [moved], now: now).projects[0]
        XCTAssertEqual(row.issue(for: value), .taskUnavailable)
        XCTAssertNil(row.task(for: value))
        var unlinked = value
        unlinked.taskID = nil
        let latest = try service.save(unlinked, in: saved, replacing: value)
        var archived = latest
        archived.archived = true
        try other.save(archived)
        XCTAssertThrowsError(try service.save(replacement, in: archived))
        XCTAssertEqual(try db.get(Project.self, id: archived.id)?.milestones, [unlinked])
    }

    func testDatesTravelAndOldProjectsLoadWithoutMilestones() throws {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let source = try store()
        let project = Project(name: "사진")
        let bytes = try Database.encoder().encode(project)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("milestones"))
        XCTAssertNil(try Database.decoder().decode(Project.self, from: bytes).milestones)
        try source.save(project)
        let service = RoadmapService(database: source)
        let instant = Date(timeIntervalSince1970: 1_800_000_000)
        let mark = RoadmapMilestone(title: "교정본", day: try date("2027-03-14"))
        let saved = try service.save(mark, in: project)
        try service.setCompleted(mark, in: saved, done: true, at: instant)
        let json = try ArchiveIO.export(.json, from: source)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let target = try store()
        try ArchiveIO.preview(json, format: .json, in: target).merge()
        let value = try XCTUnwrap(target.get(Project.self, id: project.id)?.milestones?.first)
        XCTAssertEqual(value.day, try date("2027-03-14"))
        XCTAssertEqual(value.id, mark.id)
        XCTAssertEqual(value.completedAt, instant)
        let restarted = try Database(url: target.url)
        XCTAssertEqual(try restarted.get(Project.self, id: project.id)?.milestones, [value])
    }

    func testInvalidMilestonesAreRejected() throws {
        let date = try date("2027-02-01")
        var mark = RoadmapMilestone(title: "First pass", day: date)
        XCTAssertThrowsError(try RoadmapMilestone.validate([mark, mark]))
        for title in ["\n ", "a\0b", String(repeating: "a", count: 8193)] {
            mark.title = title
            XCTAssertThrowsError(try RoadmapMilestone.validate([mark]))
        }
    }

    func testScheduleReviewPreservesEveryTargetAndSupportsUndo() throws {
        let db = try store(), now = try date("2027-02-01"), later = try date("2027-02-05")
        var project = Project(name: "Spring")
        var unscheduled = WorkItem(title: "Choose the stock")
        unscheduled.projectID = project.id
        unscheduled.deadline = now
        unscheduled.duration = 35
        var existing = WorkItem(title: "Bind")
        existing.projectID = project.id
        existing.day = later
        existing.duration = 45
        let checkpoint = RoadmapMilestone(title: "Proof ready", day: now, taskID: unscheduled.id)
        project.milestones = [checkpoint]
        try db.save(project)
        try db.storeTask(existing)
        try db.storeTask(unscheduled)
        let row = RoadmapIndex(projects: [project], tasks: [existing, unscheduled], now: now).projects[0]
        let review = try RoadmapPlan(unscheduled, on: later, in: row)
        XCTAssertEqual(review.minutesBefore, 45)
        XCTAssertEqual(review.minutesAfter, 80)
        XCTAssertTrue(review.pastDeadline)
        XCTAssertEqual(review.missedMilestones, [checkpoint])
        XCTAssertNil(try db.get(WorkItem.self, id: unscheduled.id)?.day)
        XCTAssertThrowsError(try RoadmapPlan(existing, on: now, in: row))
        XCTAssertThrowsError(try RoadmapPlan(unscheduled, on: try date("2027-01-31"), in: row))
        let receipt = try review.apply(in: db, now: now)
        XCTAssertEqual(receipt.after.day, later)
        XCTAssertEqual(receipt.after.deadline, now)
        XCTAssertEqual(try db.get(Project.self, id: project.id)?.milestones, [checkpoint])
        try Triage(database: db).undo(receipt)
        XCTAssertNil(try db.get(WorkItem.self, id: unscheduled.id)?.day)
        existing.duration = 25
        try db.storeTask(existing)
        XCTAssertThrowsError(try review.apply(in: db, now: now))
        existing.duration = 45
        try db.storeTask(existing)
        var changed = unscheduled
        changed.deadline = later
        try db.storeTask(changed)
        XCTAssertThrowsError(try review.apply(in: db, now: now))
        try db.storeTask(unscheduled)
        project.archived = true
        try db.save(project)
        XCTAssertThrowsError(try review.apply(in: db, now: now))
        XCTAssertNil(try db.get(WorkItem.self, id: unscheduled.id)?.day)
    }
}
