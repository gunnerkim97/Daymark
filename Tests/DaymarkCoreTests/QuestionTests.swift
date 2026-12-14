import XCTest
@testable import DaymarkCore

final class QuestionTests: XCTestCase {
    private func local() throws -> QuestionService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return QuestionService(database: try Database(url: folder.appendingPathComponent("state.sqlite")))
    }

    private func worker(_ service: QuestionService, task: UUID? = nil) throws -> UUID {
        try AgentService(database: service.database)
            .beginExternal(title: "Prepare the print job", agent: "Press", taskID: task, acceptsQuestions: true).id
    }
    private func choice(_ service: QuestionService, project: UUID? = nil) throws -> WorkerChoice {
        let value = WorkerChoice(title: "Page size", options: ["A4", "A5"], projectID: project)
        try service.replace(nil, with: value)
        return value
    }

    private func ask(_ service: QuestionService, _ value: WorkerChoice?) throws -> WorkerQuestion {
        try service.ask(runID: worker(service), sequence: 1, message: "How big?", choiceID: value?.id, revision: value?.revision)
    }

    func testFreeTextAndEqualTitlesNeverMergeAcrossDifferentChoiceIDs() throws {
        let api = try local()
        let size = try choice(api)
        let other = try choice(api)
        let first = try ask(api, size)
        let second = try ask(api, size)
        let third = try ask(api, other)
        let fourth = try ask(api, nil)
        let fifth = try ask(api, nil)
        let snapshot = try api.index()
        XCTAssertEqual(snapshot.waiting.count, 4)
        XCTAssertEqual(snapshot.recipients, 5)
        XCTAssertThrowsError(try QuestionReview(selected: [first, third], answer: "A5"))
        XCTAssertThrowsError(try QuestionReview(selected: [fourth, fifth], answer: "A5"))
        XCTAssertThrowsError(try QuestionReview(selected: [first, first], answer: nil))
        XCTAssertThrowsError(try QuestionReview(selected: [first, second], answer: "A3"))
        XCTAssertThrowsError(try QuestionReview(selected: [first], answer: ""))
        let plan = try QuestionReview(selected: [first, second], answer: "A5")
        let late = try ask(api, size)
        let receipt = try api.send(plan)
        XCTAssertEqual(receipt.count, 2)
        XCTAssertEqual(receipt.first?.reply?.recipientCount, 2)
        XCTAssertEqual(try api.poll(id: late.id, runID: late.runID).state, .waiting)
        XCTAssertEqual(try api.poll(id: third.id, runID: third.runID, receive: true).state, .waiting)
        XCTAssertThrowsError(try api.poll(id: first.id, runID: second.runID, receive: true))
        XCTAssertThrowsError(try api.send(plan))
        XCTAssertThrowsError(try api.withdraw([receipt[0]]))
        XCTAssertEqual(try api.database.get(AgentRun.self, id: first.runID)?.status, .awaitingWorker)
        XCTAssertThrowsError(try AgentService(database: api.database).report(id: first.runID, status: .awaitingWorker, summary: "Forged", sequence: 2))
        try api.withdraw(receipt)
        XCTAssertEqual(try api.database.get(AgentRun.self, id: first.runID)?.status, .blocked)
        XCTAssertEqual(try api.index().recipients, 6)
        XCTAssertEqual(try api.index().outbox.count, 0)
    }

    func testReceiptSurvivesReopeningAndCannotBeRescindedAfterCollection() throws {
        let api = try local()
        let size = try choice(api)
        let first = try ask(api, size)
        let second = try ask(api, size)
        let approved = try api.send(QuestionReview(selected: [first, second], answer: "A4"))
        let client = QuestionService(database: try Database(url: api.database.url))
        let status = try client.poll(id: first.id, runID: first.runID)
        XCTAssertEqual(status.state, .answered)
        XCTAssertNil(status.text)
        XCTAssertNil(status.received)
        let delivered = try client.poll(id: first.id, runID: first.runID, receive: true)
        XCTAssertEqual(delivered.text, "A4")
        XCTAssertNotNil(delivered.received)
        XCTAssertEqual(try api.poll(id: first.id, runID: first.runID, receive: true), delivered)
        XCTAssertEqual(try api.index().outbox.count, 1)
        XCTAssertEqual(try api.index().collected, 1)
        XCTAssertThrowsError(try api.withdraw(approved))
        XCTAssertEqual(try api.database.get(AgentRun.self, id: first.runID)?.status, .awaitingWorker)
        XCTAssertThrowsError(try api.remove(first))
        guard let collected = try api.database.get(WorkerQuestion.self, id: first.id) else { throw DaymarkError("Missing reply") }
        try api.remove(collected)
        XCTAssertThrowsError(try api.withdraw([approved[1]]))
        XCTAssertThrowsError(try api.poll(id: first.id, runID: first.runID))
    }

    func testChangedSequenceAndTerminalRunsInvalidateEverySelectedReply() throws {
        let api = try local()
        let size = try choice(api)
        let first = try ask(api, size)
        let second = try ask(api, size)
        let approval = try QuestionReview(selected: [first, second], answer: "A4")
        let outside = AgentService(database: try Database(url: api.database.url))
        try outside.cancel(second.runID)
        XCTAssertThrowsError(try api.send(approval))
        XCTAssertEqual(try api.poll(id: first.id, runID: first.runID).state, .waiting)
        XCTAssertEqual(try api.poll(id: second.id, runID: second.runID).state, .closed)
        let updated = try api.ask(runID: first.runID, sequence: 2, message: "Which paper?")
        XCTAssertEqual(try api.poll(id: first.id, runID: first.runID).state, .closed)
        let receipt = try api.send(QuestionReview(selected: [updated], answer: "Uncoated"))
        XCTAssertEqual(receipt.count, 1)
        try outside.report(id: first.runID, status: .running, summary: "Moved on", sequence: 3)
        let closed = try api.poll(id: updated.id, runID: first.runID, receive: true)
        XCTAssertEqual(closed.state, .closed)
        XCTAssertNil(closed.text)
    }

    func testOnlyOptedInWorkersCanSubmitAndAnExactRetryIsIdempotent() throws {
        let api = try local()
        let normal = try AgentService(database: api.database).beginExternal(title: "Watch", agent: "Observer")
        XCTAssertThrowsError(try api.ask(runID: normal.id, sequence: 1, message: "Size?"))
        XCTAssertEqual(try api.database.get(AgentRun.self, id: normal.id)?.status, .running)
        let id = try worker(api)
        XCTAssertThrowsError(try api.ask(runID: id, sequence: 0, message: "Size?"))
        XCTAssertThrowsError(try api.ask(runID: id, sequence: 1, message: "  "))
        XCTAssertThrowsError(try api.ask(runID: id, sequence: 1, message: " \u{202E} Text"))
        XCTAssertThrowsError(try api.ask(runID: id, sequence: 1, message: "Size?", revision: UUID()))
        let post = try api.ask(runID: id, sequence: 1, message: "Size?")
        XCTAssertEqual(try api.ask(runID: id, sequence: 1, message: "Size?").id, post.id)
        XCTAssertThrowsError(try api.ask(runID: id, sequence: 1, message: "Other size?"))
        XCTAssertEqual(try api.database.all(WorkerQuestion.self).count, 1)
        XCTAssertEqual(try api.database.get(AgentRun.self, id: id)?.sequence, 1)
        let receipt = try api.send(QuestionReview(selected: [post], answer: nil))
        XCTAssertEqual(receipt.count, 1)
        XCTAssertEqual(try api.poll(id: post.id, runID: id).state, .declined)
        let delivery = try api.poll(id: post.id, runID: id, receive: true)
        XCTAssertTrue(delivery.declined)
        XCTAssertNil(delivery.text)
    }

    func testProjectMoveAndRevisionGuards() throws {
        let api = try local()
        let project = Project(name: "Press")
        try api.database.save(project)
        let invalid = WorkerChoice(title: "Size", options: ["A4", "a4 "])
        XCTAssertThrowsError(try api.replace(nil, with: invalid))
        let size = try choice(api, project: project.id)
        let edit = WorkerChoice(revising: size, title: "Size", options: ["Large", "Small"], projectID: project.id)
        try api.replace(size, with: edit)
        XCTAssertThrowsError(try api.replace(size, with: nil))
        var task = WorkItem(title: "Make proof")
        task.projectID = project.id
        try api.database.save(task)
        let id = try worker(api, task: task.id)
        XCTAssertThrowsError(try api.ask(runID: id, sequence: 1, message: "Size?", choiceID: size.id, revision: size.revision))
        XCTAssertThrowsError(try ask(api, edit))
        let post = try api.ask(runID: id, sequence: 1, message: "Size?", choiceID: edit.id, revision: edit.revision)
        XCTAssertThrowsError(try api.replace(edit, with: nil))
        let plan = try QuestionReview(selected: [post], answer: "Large")
        task.projectID = nil
        try api.database.save(task)
        XCTAssertThrowsError(try api.send(plan))
        _ = try api.send(QuestionReview(selected: [post], answer: nil))
        XCTAssertTrue(try api.poll(id: post.id, runID: id, receive: true).declined)
        try api.replace(edit, with: nil)
        XCTAssertTrue(try api.choices().isEmpty)
    }
}
