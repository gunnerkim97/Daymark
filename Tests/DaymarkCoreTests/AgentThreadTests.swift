import XCTest
@testable import DaymarkCore

final class AgentThreadTests: XCTestCase {
    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("threads.sqlite"))
    }

    private func exchange(_ index: Int, after parent: AgentRun? = nil,
                          taskID: UUID? = nil, batch: UUID? = nil) -> AgentRun {
        var run = AgentRun(title: "Request \(index)", agent: "Agent \(index)", provider: .omlx,
                           request: .init(prompt: "Question \(index)", taskID: taskID, parentRunID: parent?.id))
        run.status = .completed
        run.createdAt = Date(timeIntervalSince1970: 1000 + Double(index))
        run.output = "Answer \(index)"
        run.teamBatchID = batch
        return run
    }

    func testBranchesFollowOnlyExplicitParentsWithDeterministicOrder() throws {
        let task = UUID(), batch = UUID()
        let root = exchange(1, taskID: task, batch: batch)
        let one = exchange(2, after: root), two = exchange(3, after: root)
        var nested = exchange(4, after: one)
        nested.status = .blocked
        let unrelated = exchange(5, taskID: task, batch: batch)
        let records = [unrelated, one, two, nested, root, one]
        let tree = try XCTUnwrap(AgentThread(runs: records, containing: nested.id))
        XCTAssertNil(tree.gap)
        XCTAssertEqual(tree.turns.map(\.id), [root, one, nested, two].map(\.id))
        XCTAssertEqual(tree.turns.map(\.depth), [0, 1, 2, 1])
        XCTAssertEqual(tree.turns.map(\.childCount), [2, 1, 0, 0])
        XCTAssertEqual(tree.turns.map(\.siblingNumber), [1, 1, 1, 2])
        XCTAssertEqual(tree.branchCount, 2)
        XCTAssertEqual(tree.parent(of: tree.turns[2])?.id, one.id)
        XCTAssertEqual(tree.turn(nested.id)?.run.status, .blocked)
        XCTAssertNil(tree.turn(unrelated.id))
        XCTAssertNil(AgentThread(runs: records, containing: UUID()))
        var tied = two
        tied.createdAt = one.createdAt
        let a = try XCTUnwrap(AgentThread(runs: [root, one, tied], containing: root.id))
        let b = try XCTUnwrap(AgentThread(runs: [tied, one, root], containing: one.id))
        XCTAssertEqual(a.turns.map(\.id), b.turns.map(\.id))
    }

    func testRemovedAncestorShortensHistoryAndKeepsBranchesSeparate() throws {
        let removed = exchange(1)
        let earlier = exchange(2, after: removed), peer = exchange(3, after: removed)
        let leaf = exchange(4, after: earlier)
        let tree = try XCTUnwrap(AgentThread(runs: [leaf, peer, earlier], containing: leaf.id))
        XCTAssertEqual(tree.gap, .removed)
        XCTAssertEqual(tree.rootID, earlier.id)
        XCTAssertEqual(tree.turns.map(\.id), [earlier.id, leaf.id])
        let context = try AgentThreadContext(endingAt: leaf.id) { tree.turn($0)?.run }
        XCTAssertEqual(context.runs.map(\.id), [earlier.id, leaf.id])
        XCTAssertEqual(context.boundary, .removed)
        XCTAssertThrowsError(try AgentThreadContext(endingAt: removed.id) { tree.turn($0)?.run })
    }

    func testMalformedLinksDoNotLoopOrShareIncompleteAnswers() throws {
        var one = exchange(1)
        let two = exchange(2, after: one)
        one.parentRunID = two.id
        let leaf = exchange(3, after: two)
        let tree = try XCTUnwrap(AgentThread(runs: [one, two, leaf], containing: leaf.id))
        XCTAssertEqual(tree.gap, .cycle)
        XCTAssertEqual(tree.turns.count, 3)
        XCTAssertNil(tree.turns.first?.parentNumber)
        XCTAssertThrowsError(try AgentThreadContext(endingAt: leaf.id) { tree.turn($0)?.run })
        var running = exchange(4)
        running.status = .running
        XCTAssertThrowsError(try AgentThreadContext(endingAt: running.id) { _ in running })
        running.status = .completed
        running.output = ""
        XCTAssertThrowsError(try AgentThreadContext(endingAt: running.id) { _ in running })
    }

    func testLongBranchHasBoundedModelContextAndIdenticalUnicodeExcerpts() throws {
        let db = try database()
        var path = [AgentRun]()
        for i in 1...6 {
            var run = exchange(i, after: path.last)
            if i == 5 {
                run.prompt = String(repeating: "한", count: AgentThreadContext.promptLimit) + "excluded question"
                run.output = String(repeating: "👨‍👩‍👧‍👦", count: AgentThreadContext.answerLimit) + "excluded answer"
            }
            path.append(run)
            try db.save(run)
        }
        let selected = path[5].id
        let service = AgentService(database: db)
        let context = try AgentThreadContext(endingAt: selected) { try db.get(AgentRun.self, id: $0) }
        XCTAssertEqual(context.boundary, .older)
        XCTAssertEqual(context.runs.map(\.id), Array(path.suffix(4)).map(\.id))
        XCTAssertEqual(try service.conversation(endingAt: selected).map(\.id), context.runs.map(\.id))
        let clipped = context.exchanges[2]
        XCTAssertTrue(clipped.promptClipped)
        XCTAssertTrue(clipped.answerClipped)
        XCTAssertEqual(clipped.prompt.count, 1_500)
        XCTAssertEqual(clipped.answer.count, 4_500)
        let message = try service.message(for: .init(prompt: "Continue", parentRunID: selected))
        XCTAssertTrue(message.hasSuffix(context.exchanges.map(\.message).joined(separator: "\n\n")))
        XCTAssertFalse(message.contains("excluded"))
        XCTAssertFalse(message.contains("Question 2"))
    }

    func testReviewedChangesAreCaughtBeforeEnqueuing() throws {
        let db = try database()
        let service = AgentService(database: db)
        var profile = try service.saveProfile(AgentProfile(provider: .omlx, model: "one"))
        let parent = exchange(1), selected = exchange(2, after: parent)
        try db.save(parent)
        try db.save(selected)
        var task = WorkItem(title: "Review the paper")
        try db.save(task)
        let request = AgentRequest(prompt: "Continue", profileID: profile.id, taskID: task.id, parentRunID: selected.id)
        let first = try service.review(request)
        task.notes = "Check the new proof"
        try db.save(task)
        XCTAssertThrowsError(try service.prepare(request, reviewed: first))
        let second = try service.review(request)
        try db.delete(AgentRun.self, id: parent.id)
        XCTAssertThrowsError(try service.prepare(request, reviewed: second))
        let third = try service.review(request)
        profile.model = "two"
        try service.saveProfile(profile)
        XCTAssertThrowsError(try service.prepare(request, reviewed: third))
        XCTAssertEqual(try db.all(AgentRun.self).count, 1)
        let fourth = try service.review(request)
        let queued = try service.prepare(request, reviewed: fourth)
        XCTAssertEqual(queued.model, "two")
        XCTAssertEqual(queued.status, .queued)
        XCTAssertEqual(queued.parentRunID, selected.id)
    }

    func testEarlierExclusionsSurviveNewRepliesAndLargerLimits() throws {
        let db = try database()
        let service = AgentService(database: db)
        try service.saveProfile(AgentProfile(provider: .omlx, model: "fixture"))
        let root = exchange(1), other = exchange(2, after: root), parent = exchange(3, after: other)
        for run in [root, other, parent] { try db.save(run) }
        let legacy = try Database.encoder().encode(parent)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("historyLimit"))
        XCTAssertNil(try Database.decoder().decode(AgentRun.self, from: legacy).historyLimit)
        let request = AgentRequest(prompt: "Check the proof", parentRunID: parent.id, historyLimit: 1)
        let review = try service.review(request)
        XCTAssertTrue(review.message.contains(parent.output))
        XCTAssertFalse(review.message.contains(other.output))
        XCTAssertFalse(review.message.contains(root.output))
        var next = try service.prepare(request, reviewed: review)
        next.status = .completed
        next.output = "Checked"
        try db.save(next)
        XCTAssertEqual(try db.get(AgentRun.self, id: next.id)?.request.historyLimit, 1)
        // Automatic defaults carry the chosen cap to new replies.
        XCTAssertEqual(try service.conversation(endingAt: next.id).map(\.id), [next.id])
        let later = try service.prepare(.init(prompt: "Continue", parentRunID: next.id))
        XCTAssertEqual(later.historyLimit, 1)
        // The UI can explicitly widen the window on this branch only as far
        // back as the first included exchange. Older answers stay excluded.
        let window = try AgentThreadContext(endingAt: next.id, historyLimit: 4) { try db.get(AgentRun.self, id: $0) }
        XCTAssertEqual(window.boundary, .limited)
        XCTAssertEqual(window.runs.map(\.id), [parent.id, next.id])
        XCTAssertEqual(window.selecting(nil).runs.map(\.id), [next.id])
        XCTAssertEqual(window.selecting(1).runs.count, 1)
        let wider = try service.message(for: .init(prompt: "Review", parentRunID: next.id, historyLimit: 4))
        XCTAssertTrue(wider.contains(parent.output))
        XCTAssertFalse(wider.contains(other.output))
        // A fresh follow-up to the parent still has access to its own branch.
        XCTAssertEqual(try service.conversation(endingAt: parent.id).map(\.id), [root.id, other.id, parent.id])
        XCTAssertThrowsError(try service.message(for: .init(prompt: "Missing link", historyLimit: 2)))
        for limit in [-1, 0, 5] {
            XCTAssertThrowsError(try service.prepare(.init(prompt: "Invalid", parentRunID: next.id, historyLimit: limit)))
        }
    }

    func testLongConversationUsesAnIterativeTraversal() throws {
        var path: [AgentRun] = []
        for index in 0..<3_000 { path.append(exchange(index, after: path.last)) }
        let tree = try XCTUnwrap(AgentThread(runs: path, containing: path[2_999].id))
        XCTAssertEqual(tree.branchCount, 1)
        XCTAssertEqual(tree.turns.count, path.count)
        XCTAssertEqual(tree.turns.last?.depth, path.count - 1)
    }
}
