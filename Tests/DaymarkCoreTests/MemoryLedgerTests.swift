import XCTest
@testable import DaymarkCore

final class MemoryLedgerTests: XCTestCase {
    private func workspace(_ change: (inout MemoryPolicy) -> Void = { _ in }) throws -> MemoryService {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let database = try Database(url: directory.appendingPathComponent("Fixture.sqlite"))
        let service = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.embedding = .init(provider: .off)
        policy.providers = Set(MemoryProvider.allCases)
        change(&policy)
        try service.configure(policy)
        return service
    }

    func testIndependentSourcesAndIncrementalRemoval() throws {
        let service = try workspace()
        var one = Note(title: "Pilot", body: "Heron uses Slate.\nHeron might use Cedar.")
        var two = Note(title: "Agreement", body: "Heron uses Slate.")
        try service.database.save(one)
        try service.database.save(two)
        let first = try service.synchronize()
        XCTAssertEqual(first.changedSources, 2)
        XCTAssertTrue(first.rebuilt)
        let facts = try service.timeline()
        let claim = try XCTUnwrap(facts.first { $0.statement == "Heron uses Slate" })
        XCTAssertEqual(claim.evidenceCount, 2)
        XCTAssertEqual(claim.trust, .inference)
        XCTAssertEqual(Set(claim.evidence.map(\.source.id)), [one.id, two.id])
        XCTAssertTrue(facts.contains { $0.object.name == "Cedar" && $0.trust == .speculative })
        let second = try service.synchronize()
        XCTAssertEqual(second.changedSources, 0)
        XCTAssertEqual(second.changedFacts, 0)
        XCTAssertEqual(second.index.generation, first.index.generation)
        try service.review(claim, as: .confirm)
        XCTAssertEqual(try service.fact(claim.id).trust, .confirmed)
        one.body += "\nChanged"
        try service.database.save(one)
        XCTAssertThrowsError(try service.review(claim, as: .reject))
        XCTAssertThrowsError(try service.evidence(claim.id, revision: claim.revision))
        XCTAssertEqual(try service.fact(claim.id).trust, .inference)
        two.body = "Heron uses Graphite."
        try service.database.save(two)
        let third = try service.synchronize()
        XCTAssertFalse(third.rebuilt)
        XCTAssertEqual(third.changedSources, 1)
        XCTAssertEqual(try service.fact(claim.id).evidenceCount, 1)
        try service.database.delete(Note.self, id: one.id)
        XCTAssertThrowsError(try service.fact(claim.id))
        XCTAssertEqual(try service.entities(named: "Slate").count, 0)
    }

    func testAgentPermissionsAndPrivateRevisions() async throws {
        let service = try workspace()
        var diary = DiaryEntry(day: Date())
        diary.text = "Moonstone uses Lavender."
        let db = service.database
        try db.save(diary)
        var hidden = Note(title: "Garnet", body: "Lighthouse uses Garnet.")
        hidden.tags = ["private"]
        try db.save(hidden)
        try db.save(Note(title: "Code", body: "api_key: 123456789. Hidden text."))
        let tools = MemoryService(database: db, access: .tools)
        XCTAssertThrowsError(try tools.stats())
        XCTAssertEqual(try service.timeline().count, 0)
        var policy = try MemoryPolicy.current(db).allow(db.memoryPermission(for: .init(diary)))
        policy.allowTools = true
        try service.configure(policy)
        let response = try await tools.retrieve(.init("Lavender"))
        XCTAssertGreaterThan(response.facts.count, 0)
        XCTAssertTrue(response.facts.allSatisfy { $0.evidence.first?.source.id == diary.id })
        XCTAssertFalse(response.context.contains("Garnet"))
        XCTAssertFalse(response.context.contains("api_key"))
        let evidence = try XCTUnwrap(response.facts.first)
        XCTAssertThrowsError(try tools.review(evidence, as: .confirm))
        XCTAssertThrowsError(try tools.configure(policy))
        diary.text += "\nPrivate addition"
        try db.save(diary)
        XCTAssertEqual(try tools.timeline().count, 0)
        XCTAssertEqual(try tools.explain(response.receipt.id).context, "")
        XCTAssertThrowsError(try tools.evidence(evidence.id))
        XCTAssertEqual(try tools.expand(evidence.subject.id).count, 0)
        XCTAssertEqual(try tools.similar(to: evidence.id).count, 0)
        let refreshed = try MemoryPolicy.current(db)
        try service.configure(refreshed.excluding(.init(diary)))
        XCTAssertThrowsError(try tools.explain(response.receipt.id))
        XCTAssertEqual(try tools.stats().entities, 0)
    }

    func testConflictReviewAndTemporalChange() throws {
        let service = try workspace()
        let previous = try MemoryEntry(subject: "Library", predicate: "uses storage", object: "Paper", category: .decision,
                                       details: "Temporary while waiting for shipment", starts: Date().addingTimeInterval(-86400))
        let current = try MemoryEntry(subject: "Library", predicate: "uses storage", object: "Glass", category: .decision)
        try service.add(previous)
        try service.add(current)
        let rows = try service.contradictions()
        XCTAssertEqual(rows.count, 1)
        let stats = try service.stats()
        XCTAssertEqual(stats.conflicts, 1)
        let items = try service.timeline()
        let old = try XCTUnwrap(items.first { $0.object.name == "Paper" })
        let new = try XCTUnwrap(items.first { $0.object.name == "Glass" })
        try service.review(old, as: .replace, replacement: new)
        XCTAssertEqual(try service.contradictions().count, 0)
        XCTAssertEqual(try service.timeline(filter: .former).first?.id, old.id)
        let history = try service.fact(old.id)
        XCTAssertEqual(history.supersededBy, new.id)
        XCTAssertTrue(history.active(at: Date().addingTimeInterval(-3600)))
        XCTAssertFalse(history.active(at: Date()))
        XCTAssertTrue(try service.expand(old.object.id).isEmpty)
        let corrected = try service.correct(new, object: "Crystal", details: "More precise")
        let revision = try XCTUnwrap(service.timeline(filter: .current).first)
        XCTAssertEqual(revision.evidence.first?.source.id, corrected.id)
        XCTAssertEqual(try service.fact(new.id).supersededBy, revision.id)
        try service.review(revision, as: .forget)
        XCTAssertThrowsError(try service.fact(revision.id))
        XCTAssertEqual(try service.synchronize(rebuild: true).index.edges, 0)
    }

    func testAliasMergeSplitAndPaths() throws {
        let service = try workspace()
        let first = Note(title: "People", body: "Plum depends on Dawn.")
        let second = Note(title: "Plants", body: "Dawn uses Clay.")
        let third = Note(title: "New names", body: "Morning uses Clay.")
        for value in [first, second, third] { try service.database.save(value) }
        let a = try XCTUnwrap(service.entities(named: "Plum").first)
        let b = try XCTUnwrap(service.entities(named: "Clay").first)
        let from = try XCTUnwrap(service.entities(named: "morning").first)
        let to = try XCTUnwrap(service.entities(named: "DAWN").first)
        XCTAssertEqual(try service.path(from: a.id, to: b.id).count, 2)
        XCTAssertEqual(try service.path(from: a.id, to: b.id, hops: 1).count, 0)
        _ = try service.merge(from, into: to)
        XCTAssertEqual(try service.entities(named: "Morning").first?.id, to.id)
        let combined = try XCTUnwrap(service.timeline().first { $0.subject.id == to.id && $0.object.id == b.id })
        XCTAssertEqual(combined.evidenceCount, 2)
        let split = try service.split(combined.subject, in: combined, source: .init(second), name: "Dawn studio")
        XCTAssertEqual(try service.entities(named: "Dawn studio").first?.id, split.target.id)
        XCTAssertEqual(try service.fact(combined.id).evidenceCount, 1)
        try service.removeAlias(split)
        XCTAssertEqual(try service.fact(combined.id).evidenceCount, 2)
    }

    func testProjectScopedToolsAndSourceRenames() async throws {
        var project = Project(name: "Forest")
        let other = Project(name: "Beach")
        let service = try workspace { $0.allowTools = true; $0.toolProjectID = project.id; $0.allowProposals = true }
        let db = service.database
        let tools = MemoryService(database: db, access: .tools)
        try db.save(project)
        try db.save(other)
        var one = WorkItem(title: "Submit receipt")
        one.projectID = project.id
        var two = WorkItem(title: "Private passport")
        two.projectID = other.id
        two.waitsFor = [one.id]
        try db.save(one)
        try db.save(two)
        let visible = try tools.timeline()
        XCTAssertTrue(visible.allSatisfy { $0.project == project.id })
        let blocked = try XCTUnwrap(service.timeline(project: other.id).first)
        XCTAssertThrowsError(try tools.fact(blocked.id))
        XCTAssertThrowsError(try tools.timeline(project: other.id))
        XCTAssertTrue(try tools.expand(blocked.subject.id).isEmpty)
        XCTAssertNil(try tools.stats().indexBytes)
        XCTAssertThrowsError(try tools.add(MemoryEntry(subject: "Someone", predicate: "wants", object: "coffee", category: .preference, projectID: other.id, method: .worker)))
        let allowed = try MemoryEntry(subject: "Someone", predicate: "wants", object: "coffee", category: .preference, projectID: project.id, method: .worker)
        try tools.add(allowed)
        let proposals = try tools.timeline(filter: .pending)
        XCTAssertEqual(proposals.first?.trust, .proposal)
        let run = try await tools.retrieve(.init("coffee", task: one.id, session: true))
        XCTAssertFalse(run.context.contains("coffee"))
        XCTAssertFalse(run.context.contains("passport"))
        project.name = "Orchard"
        try db.save(project)
        XCTAssertTrue(try tools.timeline().contains { $0.object.name == "Orchard" })
        XCTAssertFalse(try tools.timeline().contains { $0.statement.contains("Forest") })
    }
}
