import XCTest
@testable import DaymarkCore

final class TaskPathTests: XCTestCase {
    private func task(_ title: String, _ minutes: Int, after: [UUID] = []) -> WorkItem {
        var item = WorkItem(title: title)
        item.duration = minutes
        item.waitsFor = after
        return item
    }

    func testSharedWorkCountedOnceAndChainCanHaveFewerStages() throws {
        let a = task("A", 10)
        let b = task("B", 20, after: [a.id])
        let c = task("C", 15, after: [b.id])
        let long = task("Long branch", 50, after: [a.id])
        let last = task("End", 10, after: [c.id, long.id])
        let unrelated = task("Not part of this path", 126, after: [b.id])
        let graph = TaskDependencies([a, b, c, long, last, unrelated])
        let path = try TaskPath(endingAt: last.id, graph: graph)
        XCTAssertEqual(path.openCount, 5)
        XCTAssertEqual(path.totalMinutes, 105)
        XCTAssertTrue(path.complete)
        XCTAssertEqual(path.ready, [a.id])
        XCTAssertEqual(path.chain, [a.id, long.id, last.id])
        XCTAssertEqual(path.chainMinutes, 70)
        XCTAssertEqual(path.stages.count, 4)
        XCTAssertEqual(Set(path.stages[1]), [b.id, long.id])
        XCTAssertEqual(path.stages.last, [last.id])
        XCTAssertFalse(path.remaining.contains(unrelated.id))
    }

    func testRemovedRecordsStopReadinessAndCompletedLinksCutTraversal() throws {
        let missing = UUID()
        var middle = task("中間", 20, after: [missing])
        var goal = task("Deliver", 30, after: [middle.id])
        func make() throws -> TaskPath { try TaskPath(endingAt: goal.id, graph: TaskDependencies([goal, middle])) }
        let partial = try make()
        XCTAssertFalse(partial.complete)
        XCTAssertEqual(partial.ready, [])
        XCTAssertEqual(partial.missing, [missing])
        XCTAssertEqual(partial.totalMinutes, 50)
        middle.completedAt = Date()
        XCTAssertEqual(try make().ready, [goal.id])
        XCTAssertEqual(try make().missing, [])
        XCTAssertEqual(try make().chainMinutes, 30)
        goal.completedAt = Date()
        XCTAssertEqual(try make().chain, [])
        XCTAssertEqual(try make().stages.count, 0)
        XCTAssertEqual(try make().totalMinutes, 0)
    }

    func testTieBreakCycleAndMissingTarget() throws {
        var a = task("First", 5)
        var b = task("Second", 5)
        b.priority = 3
        let goal = task("Goal", 5, after: [a.id, b.id])
        let path = try TaskPath(endingAt: goal.id, graph: TaskDependencies([a, b, goal]))
        XCTAssertEqual(path.chain, [b.id, goal.id])
        XCTAssertThrowsError(try TaskPath(endingAt: UUID(), graph: TaskDependencies([goal])))
        a.waitsFor = [goal.id]
        XCTAssertThrowsError(try TaskPath(endingAt: goal.id, graph: TaskDependencies([goal, b, a])))
    }

    func testLargeChainUsesIterativeTraversal() throws {
        var items = [task("A", 5)]
        for index in 1..<10_000 {
            let id = items[index-1].id
            items.append(task(String(index), 5, after: [id]))
        }
        let path = try TaskPath(endingAt: items[9_999].id, graph: TaskDependencies(items))
        XCTAssertEqual(path.openCount, 10_000)
        XCTAssertEqual(path.stages.count, 10_000)
        XCTAssertEqual(path.chainMinutes, 50_000)
        XCTAssertEqual(path.chain, items.map(\.id))
    }
}
