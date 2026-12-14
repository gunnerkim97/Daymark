import XCTest
@testable import DaymarkCore

final class MemoryLedgerLifecycleTests: XCTestCase {
    private func create(_ setting: MemoryEmbeddingProvider = .off) throws -> (MemoryService, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Memory.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = Set(MemoryProvider.allCases)
        policy.allowTools = true
        policy.allowProposals = true
        policy.embedding = .init(provider: setting)
        try service.configure(policy)
        return (service, folder)
    }

    func testDocumentPreviewChangeAndRemoval() throws {
        let (service, folder) = try create()
        let repo = folder.appendingPathComponent("Sample")
        let files = FileManager.default
        try files.createDirectory(at: repo, withIntermediateDirectories: false)
        let source = repo.appendingPathComponent("Example.swift")
        let note = repo.appendingPathComponent("Notes.md")
        try Data("import Foundation\n\nstruct Client {}".utf8).write(to: source)
        try Data("Client uses Charts.".utf8).write(to: note)
        try Data("Unexpected text".utf8).write(to: repo.appendingPathComponent(".skip.md"))
        try Data("api_key=private".utf8).write(to: repo.appendingPathComponent("Notices.txt"))
        try files.createSymbolicLink(at: repo.appendingPathComponent("Shortcut.txt"), withDestinationURL: note)
        let preview = try MemoryImport(urls: [repo])
        XCTAssertEqual(preview.items.count, 2)
        XCTAssertEqual(try service.database.all(MemoryFile.self).count, 0)
        try Data("Client uses Quartz.".utf8).write(to: note)
        XCTAssertThrowsError(try service.importDocuments(preview, selected: Set(preview.items.map(\.id))))
        XCTAssertEqual(try service.database.all(MemoryFile.self).count, 0)
        let latest = try MemoryImport(urls: [repo])
        let imported = try service.importDocuments(latest, selected: Set(latest.items.map(\.id)))
        XCTAssertEqual(imported.count, 2)
        XCTAssertTrue(imported.allSatisfy { !$0.name.contains(folder.lastPathComponent) })
        let facts = try service.timeline()
        XCTAssertTrue(facts.contains { $0.predicate.rawValue == "imports" && $0.object.name == "Foundation" })
        let claim = try XCTUnwrap(facts.first { $0.object.name == "Quartz" })
        XCTAssertEqual(claim.evidence.first?.location, "text line 1")
        let file = try XCTUnwrap(imported.first { $0.name.hasSuffix("Notes.md") })
        try service.remove(file)
        XCTAssertThrowsError(try service.evidence(claim.id))
        XCTAssertTrue(files.fileExists(atPath: note.path))
        let restored = try service.importDocuments(latest, selected: Set(latest.items.map(\.id)))
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(try service.timeline().count, facts.count)
    }

    func testDurableHandoffRequiresReviewAndIsIdempotent() async throws {
        let (service, _) = try create()
        let db = service.database
        let project = Project(name: "North field")
        try db.save(project)
        try service.add(MemoryEntry(subject: "Team", predicate: "prefers", object: "Plain text",
                                    category: .preference, projectID: project.id))
        let worker = MemoryService(database: try Database(url: db.url), access: .tools)
        let brief = try await worker.retrieve(MemoryRequest("Team", project: project.id, session: true))
        XCTAssertTrue(brief.context.contains("Plain text"))
        let id = brief.receipt.id
        let outcome: [MemoryClass: String] = [.negative: "No transport available", .prospective: "Contact the station"]
        let closed = try worker.finish(session: id, subject: "Trip", outcomes: outcome)
        XCTAssertEqual(try worker.finish(session: id, subject: "Trip", outcomes: outcome), closed)
        XCTAssertThrowsError(try worker.finish(session: id, subject: "Trip", outcomes: [.semantic: "Another proposal"]))
        XCTAssertEqual(try db.all(MemoryHandoff.self).count, 1)
        let next = try await worker.retrieve(.init("Trip", project: project.id, session: true))
        XCTAssertFalse(next.context.contains("transport available"))
        let failure = try XCTUnwrap(service.timeline(category: .negative, filter: .pending).first)
        XCTAssertEqual(failure.method, .worker)
        try service.review(failure, as: .confirm)
        let reopened = MemoryService(database: try Database(url: db.url), access: .tools)
        let later = try await reopened.retrieve(.init("Trip", project: project.id, session: true))
        XCTAssertTrue(later.context.contains("No transport available"))
        XCTAssertFalse(later.context.contains("Contact the station"))
        let history = try reopened.receipts(project: project.id)
        XCTAssertEqual(history.count, 3)
        XCTAssertEqual(try reopened.explain(later.receipt.id).context, later.context)
    }

    func testEvidenceBoundProposalLosesAccessOnEdit() throws {
        let (service, _) = try create()
        var source = Note(title: "Report", body: "The client selected the harbor for the new office.")
        try service.database.save(source)
        let anchor = try XCTUnwrap(service.timeline().first?.evidence.first)
        let entry = try MemoryEntry(subject: "Client", predicate: "is based in", object: "Harbor",
                                    category: .semantic, method: .model, citation: anchor)
        try service.add(entry)
        let claim = try XCTUnwrap(service.timeline().first { $0.method == .model })
        XCTAssertEqual(claim.trust, .proposal)
        XCTAssertEqual(claim.evidence.first?.source, MemorySourceKey(source))
        source.body = "Other information"
        try service.database.save(source)
        XCTAssertThrowsError(try service.fact(claim.id))
        let later = try MemoryEntry(subject: "Client", predicate: "chose", object: "Harbor",
                                    category: .decision, method: .model, citation: anchor)
        XCTAssertThrowsError(try service.add(later))
        XCTAssertEqual(try service.database.all(MemoryEntry.self).count, 1)
    }

    func testBudgetsRelaunchAndIndexDrift() async throws {
        let (service, _) = try create()
        let db = service.database
        for i in 1...48 {
            let note = Note(title: "Trip \(i)", body: "Route \(i) " + String(repeating: "바다를 지나갑니다. ", count: i))
            try db.save(note)
        }
        var previous = 0
        for budget in MemoryBudget.allCases {
            let summary = try await service.retrieve(.init("Route", budget: budget, limit: 48))
            XCTAssertGreaterThan(summary.facts.count, previous)
            XCTAssertLessThanOrEqual(summary.receipt.estimatedTokens, budget.rawValue)
            let reopened = MemoryService(database: try Database(url: db.url))
            XCTAssertEqual(try reopened.explain(summary.receipt.id).context, summary.context)
            previous = summary.facts.count
        }
        let before = try service.stats()
        XCTAssertEqual(before.receipts, 3)
        XCTAssertGreaterThan(try service.frequent().count, 0)
        let catalog = try MemoryCatalog(db)
        try catalog.index.reset()
        let again = try service.synchronize()
        XCTAssertTrue(again.rebuilt)
        XCTAssertEqual(again.index.edges, before.relationships)
        let json = try service.export()
        XCTAssertEqual(json.split(separator: 10).count, before.relationships)
    }

    func testEmbeddingBatchInvalidatesAtPermissionBoundary() async throws {
        let (service, _) = try create(.appleEnglish)
        let note = Note(title: "Test", body: "A book is waiting at the front desk.")
        try service.database.save(note)
        let prepared = try XCTUnwrap(service.prepareVectors())
        XCTAssertTrue(prepared.texts.contains(note.body))
        let policy = try MemoryPolicy.current(service.database).excluding(.init(note))
        try service.configure(policy)
        do {
            _ = try await service.embed(prepared)
            XCTFail("A revoked source reached the model")
        } catch {}
        XCTAssertNil(try service.prepareVectors())
        XCTAssertEqual(try service.stats().relationships, 0)
        XCTAssertEqual(try service.stats().vectors, 0)
    }
}
