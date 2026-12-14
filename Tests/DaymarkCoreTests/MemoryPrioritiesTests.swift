import XCTest
@testable import DaymarkCore

final class MemoryPrioritiesTests: XCTestCase {
    private func fixture(_ count: Int = 3) throws -> (MemoryService, Project, [MemoryEntry]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Priorities.sqlite"))
        let service = MemoryService(database: db)
        let project = Project(name: "나무 활자")
        try db.save(project)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements, .projects, .tasks]
        policy.allowTools = true
        policy.autoBrief = true
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        var items = [MemoryEntry]()
        let instant = Date().addingTimeInterval(-150)
        for n in 0..<count {
            let item = try MemoryEntry(subject: "Studio", predicate: "uses", object: "Paper \(n)",
                                       category: .decision, details: "Passage \(n)", projectID: project.id, now: instant)
            try service.add(item)
            items.append(item)
        }
        return (service, project, items)
    }

    private func denied(_ operation: () async throws -> Void) async -> Bool {
        do { try await operation(); return false } catch { return true }
    }

    func testRerankSameCandidatesAndExactlyReproduceReviewedComparison() async throws {
        let (s,p,_) = try fixture()
        var trial = try await s.tryPriorities(project: p.id, query: "Studio")
        XCTAssertEqual(trial.standardContext, trial.proposedContext)
        XCTAssertEqual(trial.title, p.name)
        let ids = trial.standard.map(\.id)
        XCTAssertTrue(ids.count >= 3)
        try trial.set(.prefer, for: ids[2])
        try trial.set(.less, for: ids[0])
        XCTAssertEqual(trial.proposed.first?.id, ids[2])
        XCTAssertEqual(trial.changed, 2)
        XCTAssertTrue(trial.moved >= 2)
        XCTAssertEqual(Set(trial.proposed.map(\.id)), Set(ids))
        XCTAssertLessThanOrEqual(trial.proposedTokens, trial.budget.rawValue)
        XCTAssertFalse(trial.proposedContext.contains("Preferred in project"))
        XCTAssertTrue(try s.receipts().isEmpty)
        let preview = trial
        try trial.reset()
        XCTAssertFalse(trial.modified)
        XCTAssertEqual(trial.standardContext, trial.proposedContext)
        let old = try s.synchronize()
        try s.savePriorities(preview)
        let sync = try s.synchronize()
        XCTAssertFalse(sync.rebuilt)
        XCTAssertEqual(sync.changedSources, 0)
        XCTAssertEqual(sync.changedFacts, 0)
        XCTAssertEqual(sync.index.generation, old.index.generation)
        XCTAssertThrowsError(try s.savePriorities(preview))
        let other = MemoryService(database: try Database(url: s.database.url))
        let result = try await other.retrieve(.init("Studio", project: p.id, session: true))
        XCTAssertEqual(result.context, preview.proposedContext)
        XCTAssertTrue(result.receipt.selections[0].reasons.contains("Preferred in project briefings"))
        XCTAssertTrue(try other.explain(result.receipt.id).context == result.context)
        var saved = try await other.tryPriorities(project: p.id, query: "Studio")
        XCTAssertFalse(saved.modified)
        XCTAssertEqual(saved.choices, preview.choices)
        XCTAssertEqual(saved.proposedContext, preview.proposedContext)
        try saved.clear()
        XCTAssertEqual(saved.proposedContext, preview.standardContext)
        try other.savePriorities(saved)
        XCTAssertNil(try s.database.get(MemoryPriorities.self, id: p.id))
    }

    func testNumberedWorkerContinuationsRespectPrioritiesByteCapsAndOriginalPositions() async throws {
        let (s, project, _) = try fixture()
        let tools = MemoryService(database: s.database, access: .tools)
        var request = MemoryRequest("Studio", project: project.id, session: true)
        request.numberedCitations = true
        request.contextByteLimit = 1_800
        let before = try await tools.retrieve(request)
        let original = before.facts.map(\.id)
        XCTAssertTrue(original.count >= 3)
        var trial = try await s.tryPriorities(project: project.id, query: "Studio", receipt: before.receipt.id)
        XCTAssertEqual(trial.receiptPositions[original[2]], 3)
        try trial.set(.prefer, for: original[2])
        try s.savePriorities(trial)
        let next = try await tools.resume(before.receipt.id, with: request)
        XCTAssertEqual(next.order.first, 3)
        XCTAssertEqual(next.added, 0)
        XCTAssertEqual(next.briefing.receipt.contextByteLimit, 1_800)
        XCTAssertEqual(next.briefing.receipt.numberedCitations, true)
        let fresh = next.briefing.receipt.id
        XCTAssertEqual(try tools.citation(receipt: fresh, position: 1).fact.id, original[2])
        XCTAssertEqual(try tools.citation(receipt: before.receipt.id, position: 1).fact.id, original[0])
        XCTAssertEqual(try tools.explain(fresh).context, next.briefing.context)
        XCTAssertEqual(try s.affectedSessions(factID: original[2]).pending, 0)
        request.contextByteLimit = 1
        let tiny = try await tools.resume(fresh, with: request)
        XCTAssertTrue(tiny.order.isEmpty)
        XCTAssertTrue(tiny.briefing.context.isEmpty)
        XCTAssertEqual(tiny.dropped.count, original.count)
    }

    func testNoEffectOnSearchOtherProjectsOrUnscopedSessions() async throws {
        let (s,p,_) = try fixture()
        let foreign = Project(name: "Separate")
        try s.database.save(foreign)
        try s.add(.init(subject: "Studio", predicate: "uses", object: "Secret", category: .decision, projectID: foreign.id))
        let baseline = try await s.retrieve(.init("Studio", project: p.id))
        var trial = try await s.tryPriorities(project: p.id, query: "Studio")
        let id = try XCTUnwrap(trial.standard.last?.id)
        try trial.set(.prefer, for: id)
        try s.savePriorities(trial)
        let tools = MemoryService(database: s.database, access: .tools)
        let current = try await tools.retrieve(.init("Studio", project: p.id))
        XCTAssertEqual(current.context, baseline.context)
        for project in [nil, foreign.id] {
            let other = try await tools.retrieve(.init("Studio", project: project, session: true))
            XCTAssertFalse(other.receipt.selections.flatMap(\.reasons).contains("Preferred in project briefings"))
        }
        let session = try await tools.retrieve(.init("Studio", project: p.id, session: true))
        XCTAssertEqual(session.context, trial.proposedContext)
        XCTAssertFalse(session.context.contains("Secret"))
        XCTAssertThrowsError(try tools.savePriorities(trial))
        let refused = await denied { _ = try await tools.tryPriorities(project: p.id) }
        XCTAssertTrue(refused)
        let bytes = try Database.encoder().encode(XCTUnwrap(s.database.get(MemoryPriorities.self, id: p.id)))
        let kept = String(decoding: bytes, as: UTF8.self)
        for text in ["Studio", "Secret", "Passage", "Paper", p.name] { XCTAssertFalse(kept.contains(text)) }
    }

    func testRevisionChangeInvalidatesSavedWeightAndDoesNotRevealAnOlderTitle() async throws {
        let (s,p,items) = try fixture()
        var trial = try await s.tryPriorities(project: p.id, query: "Studio")
        let row = try XCTUnwrap(trial.rows.first { $0.fact.object.name == "Paper 0" })
        try trial.set(.prefer, for: row.id)
        try s.savePriorities(trial)
        try s.add(.init(subject: "Studio", predicate: "uses", object: "Paper 0",
                        category: .decision, details: "Updated", projectID: p.id))
        let edited = try await s.tryPriorities(project: p.id, query: "Studio")
        XCTAssertEqual(edited.stale, 1)
        XCTAssertEqual(edited.choices, [:])
        XCTAssertEqual(edited.standardContext, edited.proposedContext)
        try s.configure(MemoryPolicy.current(s.database).excluding(.init(items[0])))
        let limited = try await s.tryPriorities(project: p.id, query: "Studio")
        XCTAssertEqual(limited.stale, 1)
        XCTAssertFalse(limited.proposedContext.contains("Passage 0"))
        var draft = limited
        try draft.clear()
        try s.savePriorities(draft)
        let clean = try await s.tryPriorities(project: p.id)
        XCTAssertEqual(clean.stale, 0)
    }

    func testConflictsAndDenialsCannotLearnAndSupersededReviewCannotWrite() async throws {
        let (s,p,_) = try fixture()
        try s.add(.init(subject: "Studio", predicate: "uses", object: "Paper 0",
                        category: .decision, projectID: p.id, negated: true))
        try s.add(.init(subject: "Studio", predicate: "sells", object: "Varnish",
                        category: .decision, projectID: p.id, negated: true))
        try s.add(.init(subject: "Studio", predicate: "needs", object: "Proposed item",
                        category: .decision, projectID: p.id, method: .worker))
        var stale = try await s.tryPriorities(project: p.id, query: "Studio")
        XCTAssertFalse(stale.rows.contains { $0.fact.object.name == "Proposed item" })
        let blocked = stale.rows.filter { $0.conflict || $0.fact.negated }
        XCTAssertTrue(blocked.count >= 3)
        for row in blocked { XCTAssertThrowsError(try stale.set(.less, for: row.id)) }
        let id = try XCTUnwrap(stale.rows.first(where: \.eligible)?.id)
        try stale.set(.less, for: id)
        var other = stale
        try other.set(.prefer, for: id)
        try s.savePriorities(other)
        XCTAssertThrowsError(try s.savePriorities(stale))
        var fresh = try await s.tryPriorities(project: p.id, query: "Studio")
        try fresh.clear()
        try s.configure(MemoryPolicy.current(s.database).excluding(.init(p)))
        XCTAssertThrowsError(try s.savePriorities(fresh))
        let lost = await denied { _ = try await s.tryPriorities(project: p.id, query: "Studio") }
        XCTAssertTrue(lost)
    }

    func testReviewCurrentReceiptPassagesOnly() async throws {
        let (s,p,_) = try fixture()
        let receipt = try await s.retrieve(.init("Studio", project: p.id, session: true)).receipt
        var trial = try await s.tryPriorities(project: p.id, receipt: receipt.id)
        XCTAssertEqual(trial.receiptPositions.count, receipt.selections.count)
        let first = try XCTUnwrap(receipt.selections.first)
        XCTAssertEqual(trial.receiptPositions[first.id], 1)
        try trial.set(.prefer, for: first.id)
        let fact = try s.fact(first.id, project: p.id)
        try s.review(fact, as: .reject)
        XCTAssertThrowsError(try s.savePriorities(trial))
        let live = try await s.tryPriorities(project: p.id, receipt: receipt.id)
        XCTAssertNil(live.receiptPositions[first.id])
        XCTAssertFalse(live.rows.contains { $0.id == first.id })
        let other = Project(name: "Other")
        try s.database.save(other)
        let blocked = await denied { _ = try await s.tryPriorities(project: other.id, receipt: receipt.id) }
        XCTAssertTrue(blocked)
        XCTAssertEqual(try s.receipts().count, 1)
    }

    func testBudgetChangeCannotInsertAClaimFromOutsideTheCandidatePool() async throws {
        let (s,p,_) = try fixture(17)
        var preview = try await s.tryPriorities(project: p.id, query: "Studio", budget: .compact)
        let outside = try XCTUnwrap(preview.rows.first { row in !preview.standard.contains { $0.id == row.id } && row.eligible })
        try preview.set(.prefer, for: outside.id)
        XCTAssertLessThanOrEqual(preview.proposedTokens, 500)
        XCTAssertTrue(preview.proposed.contains { $0.id == outside.id })
        try s.savePriorities(preview)
        let request = MemoryRequest("Studio", project: p.id, budget: .compact, category: .preference, session: true)
        let filtered = try await s.retrieve(request)
        XCTAssertFalse(filtered.receipt.selections.contains { $0.id == outside.id })
        let actual = try await s.retrieve(.init("Studio", project: p.id, budget: .compact, session: true))
        XCTAssertEqual(actual.context, preview.proposedContext)
        XCTAssertLessThanOrEqual(actual.receipt.estimatedTokens, 500)
    }

    func testDesktopRemovalStillWorksWithNoProjectOrMemoryAndRejectsOldVersion() async throws {
        let (s,p,_) = try fixture()
        var trial = try await s.tryPriorities(project: p.id, query: "Studio")
        let id = try XCTUnwrap(trial.standard.first?.id)
        try trial.set(.prefer, for: id)
        try s.savePriorities(trial)
        let old = try XCTUnwrap(s.priorityProjects().first)
        XCTAssertEqual(old.id, p.id)
        XCTAssertEqual(old.count, 1)
        var next = try await s.tryPriorities(project: p.id, query: "Studio")
        try next.set(.less, for: id)
        try s.savePriorities(next)
        XCTAssertThrowsError(try s.erasePriorities(old))
        let item = try XCTUnwrap(s.priorityProjects().first)
        let reader = MemoryService(database: s.database, access: .tools)
        XCTAssertThrowsError(try reader.priorityProjects())
        XCTAssertThrowsError(try reader.erasePriorities(item))
        try s.database.delete(Project.self, id: p.id)
        var settings = try MemoryPolicy.current(s.database)
        settings.enabled = false
        try s.configure(settings)
        XCTAssertEqual(try s.priorityProjects().map(\.id), [p.id])
        try s.erasePriorities(item)
        XCTAssertTrue(try s.priorityProjects().isEmpty)
        XCTAssertThrowsError(try s.erasePriorities(item))
        XCTAssertEqual(try s.database.all(MemoryEntry.self).count, 3)
    }
}
