import XCTest
@testable import DaymarkCore

final class MemoryOutcomeTests: XCTestCase {
    private func fixture() async throws -> (MemoryService, MemoryService, Project, MemoryEntry, UUID) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("Outcomes.sqlite"))
        let memory = MemoryService(database: db)
        let project = Project(name: "활판 인쇄")
        try db.save(project)
        var policy = MemoryPolicy()
        policy.providers = [.projects, .statements]
        policy.enabled = true
        policy.allowTools = true
        policy.allowProposals = true
        policy.toolProjectID = project.id
        policy.embedding = .init(provider: .off)
        try memory.configure(policy)
        let task = try MemoryEntry(subject: "Inks", predicate: "requires", object: "Dry paper", category: .semantic,
                                   details: "The workshop checked the strain before printing.", projectID: project.id)
        try memory.add(task)
        let tools = MemoryService(database: try Database(url: db.url), access: .tools)
        var req = MemoryRequest("Inks", project: project.id, limit: 1, session: true)
        req.numberedCitations = true
        let result = try await tools.retrieve(req)
        XCTAssertEqual(result.facts.first?.subject.name, "Inks")
        return (memory, tools, project, task, result.receipt.id)
    }
    private let outcomes: [MemoryClass: String] = [.negative: "Humidity caused smears",
        .prospective: "Test another coating", .procedural: "Allow two hours to dry"]

    func testRelatedPositionsAreContextOnlyAndChoicesAreIndependent() async throws {
        let (s, tools, project, _, session) = try await fixture()
        XCTAssertNil(try s.outcomes(session: session))
        let saved = try tools.finish(session: session, subject: "Ink trial", outcomes: outcomes,
                                     startingPoints: [.negative: 1])
        XCTAssertEqual(saved.startingPoints, ["negative": 1])
        let repeated = try tools.finish(session: session, subject: "Ink trial", outcomes: outcomes,
                                        startingPoints: [.negative: 1])
        XCTAssertEqual(repeated, saved)
        XCTAssertThrowsError(try tools.finish(session: session, subject: "Ink trial", outcomes: outcomes))
        XCTAssertThrowsError(try tools.outcomes(session: session))
        XCTAssertThrowsError(try tools.sessionsWithOutcomes([session]))
        XCTAssertEqual(try s.sessionsWithOutcomes([session, UUID()], project: project.id), Set([session]))
        XCTAssertTrue(try s.sessionsWithOutcomes([session], project: UUID()).isEmpty)
        XCTAssertThrowsError(try s.sessionsWithOutcomes(Array(repeating: session, count: 61)))
        XCTAssertThrowsError(try s.outcomes(session: session, project: UUID()))
        let view = try XCTUnwrap(s.outcomes(session: session, project: project.id))
        XCTAssertEqual(view.pending, 3)
        XCTAssertEqual(view.closed, saved.closed)
        let failure = try XCTUnwrap(view.items.first { $0.fact.category == .negative })
        let plan = try XCTUnwrap(view.items.first { $0.fact.category == .prospective })
        XCTAssertTrue(failure.canConfirm)
        XCTAssertEqual(failure.background?.fact?.object.name, "Dry paper")
        XCTAssertFalse(failure.fact.readerText.contains("Dry paper"))
        XCTAssertNil(plan.background)
        let before = try await tools.retrieve(.init("Ink trial", session: true))
        XCTAssertFalse(before.context.contains("Humidity"))
        XCTAssertThrowsError(try tools.reviewOutcomes(view, choices: [failure.id: .confirm]))
        XCTAssertThrowsError(try s.reviewOutcomes(view, choices: [:]))
        try s.reviewOutcomes(view, choices: [failure.id: .confirm, plan.id: .reject])
        XCTAssertThrowsError(try s.reviewOutcomes(view, choices: [failure.id: .reject]))
        let reopened = MemoryService(database: try Database(url: s.database.url))
        let after = try XCTUnwrap(reopened.outcomes(session: session))
        XCTAssertEqual(after.pending, 1)
        XCTAssertEqual(after.items.first(where: { $0.id == failure.id })?.fact.trust, .confirmed)
        XCTAssertEqual(after.items.first(where: { $0.id == plan.id })?.fact.trust, .rejected)
        let next = try await tools.retrieve(.init("Ink trial", session: true))
        XCTAssertTrue(next.context.contains("Humidity"))
        XCTAssertFalse(next.context.contains("Test another"))
        XCTAssertFalse(next.context.contains("Allow two hours"))
        XCTAssertEqual(try s.receipts().count, 3)
    }

    func testInvalidBackgroundCannotPartiallyCloseASession() async throws {
        let (s, tools, _, _, session) = try await fixture()
        for links: [MemoryClass:Int] in [[.negative: 0], [.negative: 2], [.decision: 1], [.negative: 1, .procedural: -1]] {
            XCTAssertThrowsError(try tools.finish(session: session, subject: "Test", outcomes: outcomes, startingPoints: links))
        }
        XCTAssertTrue(try s.database.all(MemoryHandoff.self).isEmpty)
        XCTAssertEqual(try s.database.all(MemoryEntry.self).count, 1)
        XCTAssertNil(try s.outcomes(session: session))
        let unlinked = try tools.finish(session: session, subject: "Test", outcomes: outcomes)
        XCTAssertNil(unlinked.startingPoints)
        XCTAssertEqual(try s.outcomes(session: session)?.pending, 3)
    }

    func testWithdrawalHidesOriginalWordsAndBlocksMixedSave() async throws {
        let (s, tools, _, source, session) = try await fixture()
        _ = try tools.finish(session: session, subject: "Ink trial", outcomes: outcomes, startingPoints: [.negative: 1])
        let earlier = try XCTUnwrap(s.outcomes(session: session))
        try tools.database.delete(MemoryEntry.self, id: source.id)
        let changed = try XCTUnwrap(s.outcomes(session: session))
        let lost = try XCTUnwrap(changed.items.first { $0.fact.category == .negative })
        let current = try XCTUnwrap(changed.items.first { $0.fact.category == .procedural })
        XCTAssertFalse(lost.canConfirm)
        XCTAssertTrue(lost.canReview)
        XCTAssertEqual(lost.background?.status, .unavailable)
        XCTAssertNil(lost.background?.fact)
        XCTAssertThrowsError(try s.reviewOutcomes(earlier, choices: [current.id: .confirm]))
        XCTAssertThrowsError(try s.reviewOutcomes(changed, choices: [lost.id: .confirm, current.id: .confirm]))
        XCTAssertEqual(try s.outcomes(session: session)?.pending, 3)
        try s.reviewOutcomes(changed, choices: [lost.id: .reject, current.id: .confirm])
        XCTAssertEqual(try s.outcomes(session: session)?.pending, 1)
    }

    func testExpiredBackgroundFailsBeforeAddingTheFirstProposal() async throws {
        let (s, tools, _, source, session) = try await fixture()
        try s.database.delete(MemoryEntry.self, id: source.id)
        XCTAssertThrowsError(try tools.finish(session: session, subject: "Ink trial", outcomes: outcomes,
                                               startingPoints: [.negative: 1]))
        XCTAssertTrue(try s.database.all(MemoryHandoff.self).isEmpty)
        XCTAssertTrue(try s.database.all(MemoryEntry.self).isEmpty)
    }

    func testAnOutcomeThatDisagreesWithAnotherDecisionMustBeInspected() async throws {
        let (s, tools, project, _, session) = try await fixture()
        try s.add(MemoryEntry(subject: "Ink trial", predicate: "decided", object: "Uncoated",
                              category: .decision, projectID: project.id))
        _ = try tools.finish(session: session, subject: "Ink trial", outcomes: [.decision: "Coated"])
        let list = try XCTUnwrap(s.outcomes(session: session))
        let choice = try XCTUnwrap(list.items.first)
        XCTAssertTrue(choice.conflicts)
        XCTAssertFalse(choice.canConfirm)
        XCTAssertThrowsError(try s.reviewOutcomes(list, choices: [choice.id: .confirm]))
        try s.reviewOutcomes(list, choices: [choice.id: .reject])
        XCTAssertEqual(try s.outcomes(session: session)?.pending, 0)
    }

    func testMultipleSourcesAndForgottenRowsStayOutOfBatchReview() async throws {
        let (s, tools, _, _, session) = try await fixture()
        _ = try tools.finish(session: session, subject: "Ink trial", outcomes: outcomes)
        let initial = try XCTUnwrap(s.outcomes(session: session))
        let lost = try XCTUnwrap(initial.items.first { $0.fact.category == .prospective })
        try s.review(lost.fact, as: .forget)
        _ = try tools.submit(subject: "Ink trial", predicate: "failed_because",
                             object: "Humidity caused smears", category: .negative)
        let fresh = try XCTUnwrap(s.outcomes(session: session))
        XCTAssertEqual(fresh.unavailable, 1)
        XCTAssertFalse(fresh.items.contains { $0.id == lost.id })
        let shared = try XCTUnwrap(fresh.items.first { $0.fact.category == .negative })
        XCTAssertFalse(shared.singleSource)
        XCTAssertFalse(shared.canReview)
        XCTAssertThrowsError(try s.reviewOutcomes(fresh, choices: [shared.id: .reject]))
    }
}
