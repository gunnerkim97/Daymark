import XCTest
@testable import DaymarkCore

final class TaskDivisionTests: XCTestCase {
    let planner = Planner()
    private var day: Date { planner.addingDays(5, to: Date()) }

    private func db() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("split.sqlite"))
    }

    private func sample() -> WorkItem {
        var task = WorkItem(title: "Journal")
        task.duration = 91
        task.createdAt = day
        task.notes = "Finish at the printer"
        task.deadline = planner.addingDays(1, to: day)
        task.tags = ["photo"]
        task.priority = 2
        task.steps = ["Choose", "Edit", "Proof"].map { Step(title: $0) }
        task.steps[0].isDone = true
        return task
    }

    func testOriginalIdentityEffortAndAllPrerequisitesSurvive() throws {
        let db = try db()
        var first = WorkItem(title: "Interview")
        first.createdAt = day
        var original = sample()
        original.waitsFor = [first.id]
        var ship = WorkItem(title: "Ship")
        ship.waitsFor = [original.id]
        for task in [first,original,ship] { try db.storeTask(task) }
        let request = TaskDivisionRequest(count: 3)
        let preview = try TaskDivision.preview(original, request: request, tasks: [first, original, ship])
        XCTAssertEqual(preview.parts.map(\.duration), [31,30,30])
        XCTAssertEqual(preview.parts.last?.id, original.id)
        XCTAssertEqual(preview.parts.map(\.notes), ["","",original.notes])
        XCTAssertEqual(preview.parts.flatMap(\.steps), original.steps)
        XCTAssertEqual(preview.parts.map(\.waitsFor), [[first.id],[preview.parts[0].id],[preview.parts[1].id]])
        XCTAssertTrue(preview.parts.allSatisfy { $0.tags == original.tags && $0.part?.valid(for: $0.id) == true })
        XCTAssertEqual(try db.all(WorkItem.self).count, 3)
        try preview.apply(in: db)
        let graph = TaskDependencies(try db.all(WorkItem.self))
        XCTAssertEqual(graph.downstream(of: first.id).count, 4)
        XCTAssertTrue(graph.blocked(ship))
        XCTAssertThrowsError(try preview.apply(in: db))
        try preview.undo(in: db)
        XCTAssertEqual(try db.get(WorkItem.self, id: original.id), original)
        XCTAssertEqual(try db.all(WorkItem.self).count, 3)
    }

    func testStepOwnershipAndMidnightCarry() throws {
        var task = sample()
        task.day = day
        task.minute = 1425
        task.reminder = 5
        let split = try TaskDivision.preview(task, request: .init(count: 2, byStep: true), tasks: [task])
        XCTAssertEqual(split.parts.map(\.title), ["Edit","Proof"])
        XCTAssertEqual(split.parts.map(\.minute), [1425,31])
        XCTAssertEqual(split.parts.last?.day, planner.addingDays(1, to: day))
        XCTAssertEqual(split.parts.map(\.reminder), [5,nil])
        XCTAssertEqual(Set(split.parts.flatMap(\.steps).map(\.id)), Set(task.steps.map(\.id)))
        XCTAssertEqual(split.parts.last?.steps.first?.isDone, true)
    }

    func testInvalidOrAlreadyDividedTasksCannotSplit() throws {
        var task = sample()
        func run(_ count: Int, _ byStep: Bool = false) throws -> TaskDivision {
            try TaskDivision.preview(task, request: .init(count: count, byStep: byStep), tasks: [task])
        }
        XCTAssertThrowsError(try run(1))
        XCTAssertThrowsError(try run(17))
        XCTAssertThrowsError(try run(3,true))
        task.repetition = .weekly
        XCTAssertThrowsError(try run(2))
        task.repetition = .never
        task.completedAt = day
        XCTAssertThrowsError(try run(2))
        task.completedAt = nil
        let original = task
        let split = try run(2)
        task = split.parts[0]
        XCTAssertThrowsError(try run(2))
        XCTAssertThrowsError(try TaskDivision.preview(original, request: .init(count: 2), tasks: [original,task]))
    }

    func testPlanningIsAtomicAndNeverMovesUnrelatedWork() throws {
        let db = try db()
        var item = sample()
        item.day = day
        item.minute = 600
        try db.storeTask(item)
        var other = WorkItem(title: "Different task")
        other.day = day
        other.createdAt = day
        try db.storeTask(other)
        var spec = TaskDivisionRequest(count: 2, plan: .init(day: day, start: 540, end: 600))
        let insufficient = try TaskDivision.preview(item, request: spec, tasks: [other,item])
        XCTAssertEqual(insufficient.deferred.count, 1)
        XCTAssertThrowsError(try insufficient.apply(in: db))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        spec.plan?.days = 2
        let both = try TaskDivision.preview(item, request: spec, tasks: [other,item])
        XCTAssertTrue(both.ready)
        XCTAssertEqual(both.parts.map(\.day), [day,planner.addingDays(1, to: day)])
        XCTAssertEqual(both.parts.map(\.minute), [540,540])
        var busy = other
        busy.minute = 540
        try db.storeTask(busy)
        XCTAssertThrowsError(try both.apply(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: item.id), item)
        try db.storeTask(other)
        try both.apply(in: db)
        XCTAssertEqual(try db.get(WorkItem.self, id: other.id), other)
        XCTAssertEqual(try db.all(WorkItem.self).count, 3)
    }

    func testUndoProtectsSubsequentLinksAndEdits() throws {
        let db = try db()
        let original = sample()
        try db.storeTask(original)
        let preview = try TaskDivision.preview(original, request: .init(count: 2), tasks: [original])
        try preview.apply(in: db)
        var linked = WorkItem(title: "New task")
        linked.waitsFor = [preview.parts[0].id]
        try db.storeTask(linked)
        XCTAssertThrowsError(try preview.undo(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: original.id), preview.parts.last)
        try db.delete(WorkItem.self, id: linked.id)
        var changed = preview.parts[0]
        changed.notes = "Edited"
        try db.storeTask(changed)
        XCTAssertThrowsError(try preview.undo(in: db))
        XCTAssertEqual(try db.get(WorkItem.self, id: changed.id), changed)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }
}
