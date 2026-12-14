import XCTest
@testable import DaymarkCore

final class BriefingTests: XCTestCase {
    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("test.sqlite"))
    }

    func testOneBriefPerCivilDateAcrossTimeZones() throws {
        var seoul = Calendar(identifier: .gregorian), pacific = Calendar(identifier: .gregorian)
        seoul.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        pacific.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let a = try XCTUnwrap(TaskCapture.date("2027-03-14", calendar: seoul))
        let b = try XCTUnwrap(TaskCapture.date("2027-03-14", calendar: pacific))
        let original = BriefPlan(day: a, calendar: seoul)
        XCTAssertEqual(original, BriefPlan(day: b, calendar: pacific))
        XCTAssertNotEqual(original, BriefPlan(day: a, calendar: pacific))
        var proposed = original
        proposed.intention = "  One thing.  "
        let db = try database()
        let saved = try proposed.save(in: db, replacing: original)
        XCTAssertEqual(saved.intention, "One thing.")
        XCTAssertEqual(try db.get(BriefPlan.self, id: saved.id), saved)
        XCTAssertThrowsError(try proposed.save(in: db, replacing: original))
        try saved.restore(original, in: db)
        XCTAssertThrowsError(try saved.restore(original, in: db))
        XCTAssertThrowsError(try proposed.save(in: db, replacing: original))
    }

    func testThreeDifferentOpenTasksChangeNoScheduleAndProtectUndo() throws {
        let db = try database()
        let original = BriefPlan(day: Date())
        var draft = original
        var item = WorkItem(title: "Send")
        item.day = Planner().addingDays(4, to: Date())
        item.minute = 605
        try db.storeTask(item)
        let stored = try XCTUnwrap(db.get(WorkItem.self, id: item.id))
        draft.taskIDs = [item.id, item.id]
        XCTAssertThrowsError(try draft.save(in: db, replacing: original))
        draft.taskIDs = [item.id, UUID(), UUID(), UUID()]
        XCTAssertThrowsError(try draft.save(in: db, replacing: original))
        draft.taskIDs = [UUID()]
        XCTAssertThrowsError(try draft.save(in: db, replacing: original))
        draft.taskIDs = [item.id]
        let saved = try draft.save(in: db, replacing: original)
        XCTAssertEqual(try db.get(WorkItem.self, id: item.id), stored)
        XCTAssertThrowsError(try Triage(database: db).ensureUnlinked([item.id]))
        try saved.restore(original, in: db)
        try Triage(database: db).ensureUnlinked([item.id])
        var complete = item
        complete.completedAt = Date()
        try db.storeTask(complete)
        let changed = try XCTUnwrap(db.get(BriefPlan.self, id: original.id))
        draft = changed
        draft.taskIDs = [item.id]
        XCTAssertThrowsError(try draft.save(in: db, replacing: changed))
    }

    func testReviewOnlyAppliesToSameVersionOfAlert() throws {
        let db = try database()
        let now = Date()
        var run = AgentRun(title: "Find spelling", agent: "Researcher", provider: .geminiCLI)
        run.status = .blocked
        run.summary = "Keep this private"
        let original = BriefPlan(day: now)
        func snapshot(_ plan: BriefPlan) -> BriefSnapshot {
            BriefSnapshot(day: now, plan: plan, tasks: [], projects: [], agents: [run], routines: [], now: now)
        }
        let alert = try XCTUnwrap(snapshot(original).pending.first)
        var reviewed = original
        reviewed.reviewed = [alert.id]
        let saved = try reviewed.save(in: db, replacing: original)
        XCTAssertEqual(snapshot(saved).reviewed, [alert])
        XCTAssertEqual(snapshot(saved).pending.count, 0)
        let raw = String(decoding: try Database.encoder().encode(saved), as: UTF8.self)
        XCTAssertFalse(raw.contains(run.title))
        XCTAssertFalse(raw.contains(run.summary))
        run.sequence += 1
        XCTAssertEqual(snapshot(saved).pending.count, 1)
        XCTAssertEqual(snapshot(saved).reviewed.count, 0)
        run.status = .completed
        XCTAssertEqual(snapshot(saved).pending.count, 0)
    }

    func testOneAlertPerTaskAndNoUnrelatedActivityOnFutureDay() throws {
        let now = Date()
        let today = Calendar.current.startOfDay(for: now)
        var ready = WorkItem(title: "Read")
        ready.day = today
        ready.minute = 570
        var due = WorkItem(title: "Deliver")
        due.day = today
        due.deadline = today
        due.minute = 580
        due.waitsFor = [ready.id]
        var run = AgentRun(title: "Editing", agent: "Writer", provider: .omlx)
        run.status = .blocked
        var project = Project(name: "Issue")
        project.milestones = [RoadmapMilestone(title: "Publish", day: today)]
        func snapshot(_ day: Date) -> BriefSnapshot {
            BriefSnapshot(day: day, plan: nil, tasks: [due, ready], projects: [project],
                          agents: [run], routines: [], now: now)
        }
        let value = snapshot(today)
        XCTAssertEqual(value.pending.map(\.reason), [.blocked, .overlap, .due, .milestone])
        XCTAssertEqual(value.suggestions.map(\.id), [ready.id])
        project.archived = true
        XCTAssertEqual(snapshot(Planner().addingDays(1, to: today)).pending.map(\.reason), [.overdue])
    }
}
