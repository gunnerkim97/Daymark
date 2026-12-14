import XCTest
@testable import DaymarkCore

final class MemorySourceTotalsTests: XCTestCase {
    private func fixture() throws -> (MemoryService, MemoryCatalog) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("Totals.sqlite"))
        let memory = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library, .statements, .projects]
        policy.allowTools = true
        policy.embedding = .init(provider: .off)
        try memory.configure(policy)
        return (memory, try MemoryCatalog(db))
    }

    func testForgettingTheOnlyClaimRemovesItsTitleAndByteEstimateFromSources() async throws {
        let (memory, catalog) = try fixture()
        let source = try MemoryEntry(subject: "Outfit", predicate: "needs", object: "Ink", category: .semantic,
                                     details: "Only use a small quantity.")
        try memory.add(source)
        let answer = try await memory.retrieve(.init("Outfit"))
        XCTAssertGreaterThan(answer.receipt.baselineTokens, 0)
        let single = try XCTUnwrap(answer.facts.first)
        try memory.review(single, as: .forget)
        let following = try await memory.retrieve(.init("Outfit"))
        XCTAssertTrue(following.facts.isEmpty)
        XCTAssertEqual(following.receipt.baselineTokens, 0)
        XCTAssertTrue(try memory.sources().isEmpty)
        XCTAssertEqual(try memory.stats().sources, 0)
        XCTAssertEqual(try catalog.values("SELECT title FROM catalog"), [""])
        XCTAssertThrowsError(try memory.sourceDetail(.init(source)))
        // A forget decision concerns graph access. The authored entry is
        // still available for deliberate removal through saved copies.
        XCTAssertEqual(try memory.database.get(MemoryEntry.self, id: source.id), source)
    }

    private func verify(_ service: MemoryService, _ store: MemoryCatalog, projects: [UUID]) throws {
        _ = try service.synchronize()
        for project in [nil] + projects.map(Optional.some) {
            let filter = project == nil ? "" : " AND project=?"
            let args = project.map { [$0.uuidString] } ?? []
            let expected = try store.count("SELECT count(*) FROM catalog WHERE occurrences>0" + filter, args)
            let bytes = try store.count("SELECT coalesce(sum(sourceBytes),0) FROM catalog WHERE occurrences>0" + filter, args)
            let totals = try store.sourceTotals(project: project)
            XCTAssertEqual(totals.sources, expected)
            XCTAssertEqual(totals.bytes, bytes)
            XCTAssertEqual(try service.stats(project: project).sources, expected)
            XCTAssertEqual(try store.baseline(project), MemoryContext.estimate(bytes))
        }
        XCTAssertEqual(try store.count("SELECT count(*) FROM sourceTotals WHERE sources=0 OR bytes<=0"), 0)
    }

    func testPartialForgettingCountsRemainingDistinctLocationsOnly() throws {
        let (service, store) = try fixture()
        let source = Note(title: "Sample", body: "Harbor uses Chalk.\nHarbor uses Charcoal.")
        try service.database.save(source)
        let facts = try service.sourceDetail(.init(source)).facts
        let first = try XCTUnwrap(facts.first { $0.object.name == "Chalk" })
        let bytes = try store.sourceTotals(project: nil).bytes
        try service.review(first, as: .forget)
        try verify(service, store, projects: [])
        // A literal passage and a parsed claim can occupy the same
        // location. The remaining passage still contributes once.
        XCTAssertEqual(try store.sourceTotals(project: nil).bytes, bytes)
        let remaining = try service.sourceDetail(.init(source)).facts
        XCTAssertEqual(remaining.count, facts.count - 1)
        let literal = try XCTUnwrap(remaining.first { $0.evidence.first?.location == first.evidence.first?.location })
        try service.review(literal, as: .forget)
        try verify(service, store, projects: [])
        XCTAssertEqual(try store.sourceTotals(project: nil).bytes, bytes - (first.evidence[0].quote.utf8.count + 1))
        XCTAssertEqual(try service.sourceDetail(.init(source)).facts.count, facts.count - 2)
        XCTAssertEqual(try service.sources().count, 1)
        let reduced = try store.sourceTotals(project: nil).bytes
        _ = try service.synchronize(rebuild: true)
        XCTAssertEqual(try store.sourceTotals(project: nil).bytes, reduced)
    }

    func testSourceMoveAcrossProjectsVisibilityAndUnfilingFollowDependencies() throws {
        let (service, store) = try fixture()
        let db = try Database(url: service.database.url)
        let a = Project(name: "Marina")
        let b = Project(name: "Park")
        let projects = [a.id, b.id, UUID()]
        var options = try MemoryPolicy.current(db)
        options.providers.insert(.tasks)
        try service.configure(options)
        try db.save(a)
        try db.save(b)
        var task = WorkItem(title: "Print tickets")
        task.projectID = a.id
        try db.save(task)
        var note = Note(title: "Labels", body: "표지판은 한글을 사용합니다.")
        note.taskID = task.id
        try db.save(note)
        try verify(service, store, projects: projects)
        let initial = try store.sourceTotals(project: a.id).sources
        task.projectID = b.id
        try db.save(task)
        try verify(service, store, projects: projects)
        XCTAssertEqual(try store.sourceTotals(project: a.id).sources, initial - 2)
        note.tags = ["private"]
        try db.save(note)
        try verify(service, store, projects: projects)
        XCTAssertEqual(try store.sourceTotals(project: b.id).sources, initial - 1)
        note.taskID = nil
        note.tags = []
        try db.save(note)
        try verify(service, store, projects: projects)
        let outside = try store.sourceTotals(project: nil).sources
        try db.delete(Note.self, id: note.id)
        try verify(service, store, projects: projects)
        XCTAssertEqual(try store.sourceTotals(project: nil).sources, outside - 1)
        let old = try store.sourceTotals(project: nil)
        XCTAssertThrowsError(try store.db.transaction {
            try store.subtractSource(MemorySourceKey(task).key)
            throw CancellationError()
        })
        XCTAssertEqual(try store.sourceTotals(project: nil).bytes, old.bytes)
        try verify(service, store, projects: projects)
    }

    func testOlderTotalsRecountPreservesReceiptsAndProjectScope() async throws {
        let (service, store) = try fixture()
        let project = Project(name: "Folio")
        try service.database.save(project)
        let seed = try MemoryEntry(subject: "Orchard", predicate: "uses", object: "Cyan", category: .decision,
                                   projectID: project.id)
        try service.add(seed)
        let reply = try await service.retrieve(.init("Orchard", project: project.id))
        var state = try XCTUnwrap(store.state())
        state.totals = nil
        try store.save(state)
        try store.db.memoryQuery("DELETE FROM sourceTotals")
        let reopened = MemoryService(database: try Database(url: service.database.url), access: .tools)
        XCTAssertEqual(try reopened.explain(reply.receipt.id).context, reply.context)
        XCTAssertEqual(try store.state()?.totals, MemoryCatalog.totalsVersion)
        XCTAssertEqual(try store.state()?.generation, state.generation)
        try verify(service, store, projects: [project.id])
        XCTAssertEqual(try store.baseline(project.id), reply.receipt.baselineTokens)
    }

    func testOlderCatalogWithForgottenDataIsReprojected() async throws {
        let (service, store) = try fixture()
        let source = try MemoryEntry(subject: "Cottage", predicate: "needs", object: "Paint", category: .prospective)
        try service.add(source)
        let row = try XCTUnwrap(service.timeline().first)
        try service.review(row, as: .forget)
        var state = try XCTUnwrap(store.state())
        state.totals = nil
        try store.save(state)
        try store.db.memoryQuery("UPDATE catalog SET title='Earlier copy',sourceBytes=999,occurrences=1")
        let reopened = MemoryService(database: try Database(url: service.database.url), access: .tools)
        let reply = try await reopened.retrieve(.init("Cottage"))
        XCTAssertEqual(reply.receipt.baselineTokens, 0)
        XCTAssertTrue(reply.facts.isEmpty)
        XCTAssertEqual(try store.values("SELECT title FROM catalog"), [""])
        XCTAssertEqual(try store.state()?.totals, MemoryCatalog.totalsVersion)
        try verify(service, store, projects: [])
    }
}
