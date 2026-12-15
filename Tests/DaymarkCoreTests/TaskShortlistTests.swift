import XCTest
@testable import DaymarkCore

final class TaskShortlistTests: XCTestCase {
    func testTwoPlacesSettleWithoutOrderingTheWinners() throws {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        var question = try TaskShortlist(ids: [a, b, c, d], target: 2)
        try question.prefer(a, over: c)
        try question.prefer(a, over: d)
        try question.prefer(b, over: c)
        XCTAssertEqual(question.guaranteed, [a])
        XCTAssertEqual(question.possible, [b, d])
        XCTAssertEqual(question.out, [c])
        XCTAssertEqual(question.next?.left, b)
        XCTAssertEqual(question.next?.right, d)
        let prior = question
        try question.prefer(b, over: d)
        XCTAssertEqual(question.guaranteed, [a, b])
        XCTAssertTrue(question.isSettled)
        XCTAssertNil(question.next)
        XCTAssertEqual(question.comparisonCount, 4)
        XCTAssertEqual(question.rows.map(\.earliest), [1, 1, 3, 3])
        XCTAssertEqual(question.rows.map(\.latest), [2, 2, 4, 4])
        question.undo()
        XCTAssertEqual(question, prior)
        XCTAssertThrowsError(try question.prefer(c, over: a)) { error in
            XCTAssertEqual(error as? TaskShortlist.Failure, .cycle([c, a, c]))
        }
        XCTAssertEqual(question, prior)
    }

    func testInvalidInputsAndTransitiveCyclesLeaveSessionIntact() throws {
        let a = UUID(), b = UUID(), c = UUID()
        for pool in [[], [a], [a, a], (0..<17).map { _ in UUID() }] {
            XCTAssertThrowsError(try TaskShortlist(ids: pool, target: 1))
        }
        for count in [-1, 0, 4] {
            XCTAssertThrowsError(try TaskShortlist(ids: [a, b, c], target: count))
        }
        var question = try TaskShortlist(ids: [a, b, c], target: 2)
        try question.prefer(a, over: b)
        try question.prefer(b, over: c)
        let prior = question
        try question.prefer(a, over: c) // Already implied
        XCTAssertThrowsError(try question.prefer(a, over: a))
        XCTAssertThrowsError(try question.prefer(UUID(), over: a))
        XCTAssertThrowsError(try question.prefer(b, over: UUID()))
        XCTAssertThrowsError(try question.prefer(c, over: a)) { error in
            XCTAssertEqual(error as? TaskShortlist.Failure, .cycle([c, a, b, c]))
        }
        question.skip()
        question.resumeSkipped()
        XCTAssertEqual(question, prior)
    }

    func testSkipsDoNotVoteAndUndoRestoresEachQuestion() throws {
        let ids = (0..<4).map { _ in UUID() }
        var question = try TaskShortlist(ids: ids, target: 2)
        let initial = question
        var pairs = Set<Set<UUID>>()
        for _ in 0..<6 {
            let pair = try XCTUnwrap(question.next)
            XCTAssertTrue(pairs.insert([pair.left, pair.right]).inserted)
            question.skip()
            XCTAssertEqual(question.rows, initial.rows)
        }
        XCTAssertFalse(question.isSettled)
        XCTAssertNil(question.next)
        XCTAssertEqual(question.skippedCount, 6)
        XCTAssertEqual(question.comparisonCount, 0)
        let paused = question
        question.resumeSkipped()
        XCTAssertEqual(question.next, initial.next)
        XCTAssertEqual(question.skippedCount, 0)
        question.undo()
        XCTAssertEqual(question, paused)
        for _ in 0..<7 { question.undo() }
        XCTAssertFalse(question.canUndo)
        XCTAssertEqual(question, initial)
        question.skip()
        try question.prefer(ids[0], over: ids[2])
        try question.prefer(ids[2], over: ids[1])
        XCTAssertEqual(question.skippedCount, 0)
        question.undo()
        XCTAssertEqual(question.skippedCount, 1)
    }

    /// Independent oracle. Enumerate all assignments of distinct one-based
    /// ranks, then discard orders violating the explicit preferences.
    private func permutations(_ n: Int) -> [[Int]] {
        var ranks = Array(1...n), result = [[Int]]()
        func visit(_ start: Int) {
            if start == n { result.append(ranks); return }
            for i in start..<n {
                ranks.swapAt(i, start)
                visit(start + 1)
                ranks.swapAt(i, start)
            }
        }
        visit(0)
        return result
    }

    func testBoundsAndStatusMatchEveryValidOrderThroughEightTasks() throws {
        for n in 2...8 {
            let ids = (0..<n).map { _ in UUID() }
            let orders = permutations(n)
            let p = [3, 0, 6, 1, 7, 4, 2, 5].filter { $0 < n }
            let chain = Array(zip(p, p.dropFirst()))
            let star = p.dropFirst().map { (p[0], $0) }
            let branches = (1..<n).map { (p[($0 - 1) / 2], p[$0]) }
            let sparse = stride(from: 0, to: n - 1, by: 2).map { (p[$0], p[$0 + 1]) }
            for edges in [[], chain, star, branches, sparse] {
                let valid = orders.filter { ranks in edges.allSatisfy { ranks[$0.0] < ranks[$0.1] } }
                let earliest = ids.indices.map { i in valid.map { $0[i] }.min() ?? 0 }
                let latest = ids.indices.map { i in valid.map { $0[i] }.max() ?? 0 }
                for k in 1...n {
                    var question = try TaskShortlist(ids: ids, target: k)
                    for (a, b) in edges { try question.prefer(ids[a], over: ids[b]) }
                    XCTAssertEqual(question.rows.map(\.id), ids)
                    XCTAssertEqual(question.rows.map(\.earliest), earliest)
                    XCTAssertEqual(question.rows.map(\.latest), latest)
                    for i in ids.indices {
                        let expected: TaskShortlist.Status = earliest[i] > k ? .out : (latest[i] <= k ? .guaranteed : .possible)
                        XCTAssertEqual(question.rows[i].status, expected)
                    }
                    XCTAssertEqual(question.next == nil, question.guaranteed.count == k)
                }
            }
        }
    }

    func testNextPairMinimizesWorstRemainingAmbiguityAcrossFourTaskGraphs() throws {
        let ids = (0..<4).map { _ in UUID() }
        let edges = [(2, 0), (2, 3), (2, 1), (0, 3), (0, 1), (3, 1)]
        let all = permutations(ids.count)
        for mask in 0..<(1 << edges.count) {
            let answers = edges.indices.filter { mask & (1 << $0) != 0 }.map { edges[$0] }
            let valid = all.filter { ranks in answers.allSatisfy { ranks[$0.0] < ranks[$0.1] } }
            for k in 1...3 {
                var question = try TaskShortlist(ids: ids, target: k)
                for (a, b) in answers { try question.prefer(ids[a], over: ids[b]) }
                func ambiguous(_ orders: [[Int]]) -> Int {
                    ids.indices.filter { i in
                        orders.contains { $0[i] <= k } && orders.contains { $0[i] > k }
                    }.count
                }
                func worst(_ i: Int, _ j: Int) -> Int? {
                    let a = valid.filter { $0[i] < $0[j] }, b = valid.filter { $0[i] > $0[j] }
                    guard !a.isEmpty, !b.isEmpty else { return nil }
                    return max(ambiguous(a), ambiguous(b))
                }
                if ambiguous(valid) == 0 {
                    XCTAssertNil(question.next)
                } else {
                    let next = try XCTUnwrap(question.next)
                    let i = try XCTUnwrap(ids.firstIndex(of: next.left))
                    let j = try XCTUnwrap(ids.firstIndex(of: next.right))
                    let best = edges.compactMap { worst($0.0, $0.1) }.min()
                    XCTAssertEqual(worst(i, j), best)
                }
            }
        }
    }

    func testSixteenTasksNeverRepeatAPairAndSettleWithTheRightMembers() throws {
        let ids = (0..<16).map { _ in UUID() }
        let rank = Dictionary(uniqueKeysWithValues: ids.indices.map { (ids[$0], ($0 * 7) % 16) })
        for k in [1, 8, 15] {
            var question = try TaskShortlist(ids: ids, target: k)
            var seen = Set<Set<UUID>>()
            for _ in 0..<120 {
                guard let pair = question.next else { break }
                XCTAssertTrue(seen.insert([pair.left, pair.right]).inserted)
                let left = try XCTUnwrap(rank[pair.left]), right = try XCTUnwrap(rank[pair.right])
                if left < right { try question.prefer(pair.left, over: pair.right) }
                else { try question.prefer(pair.right, over: pair.left) }
            }
            XCTAssertTrue(question.isSettled)
            XCTAssertEqual(question.guaranteed, ids.filter { rank[$0, default: 16] < k })
            if k == 1 || k == 15 { XCTAssertEqual(question.comparisonCount, 15) }
        }
    }
}
