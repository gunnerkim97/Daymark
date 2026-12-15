import XCTest
@testable import DaymarkCore

final class TaskDependenciesTests: XCTestCase {
    let planner = Planner()
    var day: Date { planner.addingDays(8, to: Date()) }

    private func database() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("chain.sqlite"))
    }
    private func task(_ title: String, after: [WorkItem] = [], minute: Int? = nil) -> WorkItem {
        var row = WorkItem(title: title)
        row.waitsFor = after.map(\.id)
        row.day = day
        row.minute = minute
        row.createdAt = day
        return row
    }

    func testGraphOrderAndCycles() throws {
        let db = try database()
        var a = task("A")
        let b = task("B", after: [a]), c = task("C", after: [a])
        let d = task("D", after: [b,c])
        let records = [a,b,c,d]
        for row in records { try db.storeTask(row) }
        let graph = TaskDependencies(records)
        XCTAssertEqual(graph.downstream(of: a.id), Set([b.id,c.id,d.id]))
        XCTAssertEqual(graph.waitingOn(d), [b.id,c.id])
        XCTAssertEqual(TaskDependencies.planningOrder([d,c,b,a]).map(\.id), [a.id,b.id,c.id,d.id])
        try graph.checkForCycles()
        for ids in [[a.id], [d.id], [b.id], [UUID()], [d.id,d.id]] {
            a.waitsFor = ids
            XCTAssertThrowsError(try db.storeTask(a))
        }
        a.waitsFor = [d.id]
        XCTAssertThrowsError(try TaskDependencies([a,b,c,d]).checkForCycles())
        let stored = try db.get(WorkItem.self, id: a.id)
        XCTAssertEqual(stored?.waitsFor, [])
    }

    func testCombinedOfflineLinksIdentifyOnlyTheCycleAndAllowRepair() throws {
        let db = try database()
        var a = task("Photo")
        var b = task("Caption")
        let c = task("Review", after: [b])
        let dependent = task("Print", after: [c])
        a.waitsFor = [c.id, UUID()]
        b.waitsFor = [a.id]
        for t in [a, b, c, dependent] { try db.save(t) }
        let loop = TaskDependencies(try db.all(WorkItem.self)).firstCycle()
        XCTAssertEqual(Set(loop.map(\.id)), Set([a.id, b.id, c.id]))
        for (step, next) in zip(loop, loop.dropFirst() + loop.prefix(1)) {
            XCTAssertTrue(step.waitsFor.contains(next.id))
        }
        b.waitsFor = []
        try db.storeTask(b)
        XCTAssertTrue(TaskDependencies(try db.all(WorkItem.self)).firstCycle().isEmpty)
    }

    func testReadyAndMissingAreDistinct() throws {
        let db = try database()
        let first = task("Draft")
        var next = task("Review", after: [first])
        try db.storeTask(first)
        try db.storeTask(next)
        try db.setCompleted(first.id, done: true)
        let graph = TaskDependencies(try db.all(WorkItem.self))
        XCTAssertFalse(graph.blocked(next))
        try db.delete(WorkItem.self, id: first.id)
        next.title = "Review on Monday"
        try db.storeTask(next)  // A missing link must not make the task impossible to edit.
        let missing = TaskDependencies(try db.all(WorkItem.self))
        XCTAssertTrue(missing.blocked(next))
        XCTAssertTrue(planner.preview(tasks: [next], request: .init(day: day)).deferred.first?.reason.contains("missing") == true)
        next.waitsFor = []
        try db.storeTask(next)
        XCTAssertNil(next.prerequisites)
        XCTAssertFalse(missing.blocked(next))
    }

    func testRecurringLinkAppliesOnlyToOriginalOccurrence() throws {
        let db = try database()
        let first = task("Onboard")
        var daily = task("Check", after: [first])
        daily.repetition = .daily
        try db.storeTask(first)
        try db.storeTask(daily)
        let original = try db.setCompleted(daily.id, done: true)
        let following = try db.get(WorkItem.self, id: XCTUnwrap(original.nextID))
        XCTAssertEqual(original.waitsFor, [first.id])
        XCTAssertEqual(following?.waitsFor, [])
    }

    func testSchedulingPromotesThePrerequisiteAndHonorsGaps() throws {
        let a = task("Draft")
        var b = task("Review", after: [a])
        b.priority = 3
        let fixed = task("Printing", after: [b], minute: 615)
        let request = PlannerRequest(day: day, gap: 5)
        let preview = planner.preview(tasks: [b,a,fixed], request: request)
        XCTAssertEqual(preview.changes.map(\.id), [a.id]) // 10:15 printing with a 5m buffer leaves no time for review.
        XCTAssertEqual(preview.deferred.map(\.id), [b.id])
        let later = task("Printing", after: [b], minute: 630)
        let valid = planner.preview(tasks: [b,a,later], request: request)
        XCTAssertEqual(valid.changes.map(\.id), [a.id,b.id])
        XCTAssertEqual(valid.changes.map(\.after.minute), [540,585])
        XCTAssertTrue(valid.deferred.isEmpty)
        let excluded = planner.preview(tasks: [a,b], request: .init(day: day, excluded: [a.id]))
        XCTAssertEqual(excluded.changes.count, 0)
        XCTAssertTrue(excluded.deferred.first?.reason.contains("Draft") == true)
    }

    func testFindOpeningSeesUntimedPrerequisitesWithoutSchedulingThem() throws {
        var a = task("First")
        let b = task("Next", after: [a], minute: 615)
        let c = task("Other")
        let request = PlannerRequest(day: day)
        let waiting = planner.opening(for: b, tasks: [a,b,c], request: request)
        XCTAssertTrue(waiting.changes.isEmpty)
        XCTAssertEqual(waiting.deferred.count, 1)
        XCTAssertTrue(waiting.deferred.first?.reason.contains("First") == true)
        a.completedAt = day
        let ready = planner.opening(for: b, tasks: [a,b,c], request: request)
        XCTAssertEqual(ready.changes.map(\.id), [b.id])
        XCTAssertEqual(ready.changes.first?.after.minute, 540)
    }

    func testMidnightAndPastButUnfinishedBlocks() throws {
        var earlier = task("Prepare", minute: 1430)
        earlier.day = planner.addingDays(-1, to: day)
        let later = task("Upload", after: [earlier])
        let request = PlannerRequest(day: day, start: 0, end: 120)
        let preview = planner.preview(tasks: [earlier,later], request: request)
        XCTAssertEqual(preview.changes.first?.after.minute, 30)
        var stale = request
        stale.now = planner.date(on: day, minute: 30)!
        let passed = planner.preview(tasks: [earlier,later], request: stale)
        XCTAssertTrue(passed.changes.isEmpty)
        XCTAssertTrue(passed.deferred.first?.reason.contains("passed") == true)
        earlier.completedAt = Date()
        XCTAssertEqual(planner.preview(tasks: [earlier,later], request: stale).changes.count, 1)
    }

    func testRecheckWhenASeparateClientChangesTheOrder() throws {
        let db = try database()
        let a = task("Pick up", minute: 540)
        let b = task("Deliver", after: [a])
        try db.storeTask(a)
        try db.storeTask(b)
        let window = PlannerRequest(day: day)
        let changes = planner.preview(tasks: [a,b], request: window).changes
        XCTAssertEqual(changes.first?.after.minute, 570)
        var updated = a
        updated.minute = 690
        try db.storeTask(updated)
        XCTAssertThrowsError(try planner.apply(changes, to: db))
        let saved = try db.get(WorkItem.self, id: b.id)
        XCTAssertNil(saved?.minute)
        let proposal = try XCTUnwrap(changes.first)
        XCTAssertThrowsError(try planner.checkOpening(proposal, tasks: [updated,b], request: window))
        XCTAssertTrue(planner.warnings(for: proposal.after, tasks: [updated,b]).contains { $0.contains("Pick up") })
        try planner.apply(changes, to: db, allowConflicts: true)
        let forced = try db.get(WorkItem.self, id: b.id)
        XCTAssertEqual(forced?.minute, 570)
    }

    func testVeryDeepChainAvoidsRecursiveCalls() throws {
        var rows = [WorkItem]()
        for index in 0..<5000 {
            var row = WorkItem(title: String(index))
            if let last = rows.last { row.waitsFor = [last.id] }
            rows.append(row)
        }
        let graph = TaskDependencies(rows)
        try graph.checkForCycles()
        XCTAssertEqual(TaskDependencies.planningOrder(rows.reversed()).map(\.id), rows.map(\.id))
        XCTAssertEqual(graph.downstream(of: rows[0].id).count, 4999)
        rows[0].waitsFor = [rows[4999].id]
        XCTAssertThrowsError(try TaskDependencies(rows).checkForCycles())
    }
}
