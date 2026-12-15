import XCTest
@testable import DaymarkCore

final class MeaningSearchTests: XCTestCase {
    private func makeService(_ provider: MemoryEmbeddingProvider, loopback: Bool = false) throws -> MemoryService {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("Meaning.sqlite"))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.embedding = .init(provider: provider)
        policy.indexOnLoopback = loopback
        policy.providers = [.tasks, .library]
        try db.save(policy)
        return MemoryService(database: db)
    }

    private static let direction: [Float] = [1] + Array(repeating: 0, count: 1023)

    private func fixture(weakTask: Bool = false) throws -> (MemoryService, Note) {
        let service = try makeService(.localQwen)
        let note = Note(title: "Loading bay", body: "Use a reinforced box.\nAdd two paper seals.")
        var privateNote = Note(title: "Confidential", body: "Use a reinforced box.")
        privateNote.tags = ["비공개"]
        var task = WorkItem(title: "Wrap samples")
        task.notes = "Fit the box inside a crate."
        try service.database.save(note)
        try service.database.save(privateNote)
        try service.database.storeTask(task)
        _ = try service.synchronize()
        let catalog = try MemoryCatalog(service.database)
        let facts = try service.timeline().filter { $0.predicate.rawValue == "records" }
        XCTAssertTrue(facts.allSatisfy { $0.evidence.first?.source.id != privateNote.id })
        XCTAssertTrue(facts.count >= 3)
        let distractor: [Float] = [0.1, 0.9949874] + Array(repeating: 0, count: 1022)
        try catalog.index.apply(upsert: facts.map {
            let weak = weakTask && $0.evidence.first?.source.id == task.id
            return $0.edge(vectors: [weak ? distractor : Self.direction])
        })
        let state = try XCTUnwrap(catalog.state())
        let revision = try catalog.index.stats().generation
        try catalog.save(.init(scan: state.scan, generation: revision, nextChange: state.nextChange,
                               synced: state.synced, affected: state.affected, indexed: state.indexed))
        return (service, note)
    }

    func testMeaningSearchDeduplicatesCurrentSourcesLimitsByKindAndDoesNotWrite() async throws {
        let (service, note) = try fixture()
        let before = service.database.version
        let labels = try await service.meaningSearch("포장 방법", only: .note, limit: 1) { settings, text in
            XCTAssertEqual(settings.provider, .localQwen)
            XCTAssertEqual(text, "포장 방법")
            return Self.direction
        }
        XCTAssertEqual(labels.status, .ready)
        XCTAssertEqual(labels.results.map(\.hit.id), [note.id])
        let all = try await service.meaningSearch("package safety") { _, _ in Self.direction }
        XCTAssertEqual(all.results.count, 2)
        XCTAssertEqual(Set(all.results.map(\.hit.title)), ["Loading bay", "Wrap samples"])
        XCTAssertTrue(try service.receipts().isEmpty)
        XCTAssertEqual(service.database.version, before)
    }

    func testMeaningRanksTheClosestPassageAboveAnUnrelatedExactPhrase() async throws {
        let (service, note) = try fixture(weakTask: true)
        let page = try await service.meaningSearch("Wrap samples") { _, _ in Self.direction }
        XCTAssertEqual(page.results.first?.hit.id, note.id)
        XCTAssertEqual(page.results.last?.hit.title, "Wrap samples")
    }

    func testMeaningSearchNeverUsesAnApprovedLoopbackServerOrAnOffModel() async throws {
        for provider in [MemoryEmbeddingProvider.off, .server] {
            let service = try makeService(provider, loopback: provider == .server)
            try service.database.save(Note(title: "Sample", body: "Some content."))
            _ = try service.synchronize()
            let page = try await service.meaningSearch("partial") { _, _ in
                throw DaymarkError("A partial query must stay out of all network transports")
            }
            XCTAssertEqual(page.status, .localModelRequired)
            XCTAssertTrue(page.results.isEmpty)
        }
    }

    func testMeaningSearchRejectsStalePermissionBeforeAndDuringEncoding() async throws {
        let (service, note) = try fixture()
        let hidden = try await service.meaningSearch("포장", disabledModules: ["library"]) { _, _ in
            throw DaymarkError("Do not encode while a source switch is changing")
        }
        XCTAssertEqual(hidden.status, .unavailable)
        let writer = try Database(url: service.database.url)
        let result = try await service.meaningSearch("box") { _, _ in
            var replacement = note
            replacement.tags = ["no-memory"]
            try writer.save(replacement)
            return Self.direction
        }
        XCTAssertEqual(result.status, .unavailable)
        XCTAssertTrue(result.results.isEmpty)
        let stale = try await service.meaningSearch("box") { _, _ in
            throw DaymarkError("Do not run inference against a stale generation")
        }
        XCTAssertEqual(stale.status, .unavailable)
    }

    func testMeaningSearchRejectsInvalidEmbeddingAndSkipsQueriesWithoutVectors() async throws {
        let service = try makeService(.localQwen)
        try service.database.save(Note(title: "Example", body: "Pending"))
        _ = try service.synchronize()
        let pending = try await service.meaningSearch("shipping") { _, _ in
            throw DaymarkError("No indexed vectors")
        }
        XCTAssertEqual(pending.status, .vectorsPending)
        let (indexed, _) = try fixture()
        let invalid = try await indexed.meaningSearch("shipping") { _, _ in [Float.nan] }
        XCTAssertEqual(invalid.status, .modelUnavailable)
        let long = try await indexed.meaningSearch(String(repeating: "가", count: 401))
        XCTAssertEqual(long.status, .tooLong)
        let unsupported = try await indexed.meaningSearch("shipping", only: .run)
        XCTAssertEqual(unsupported.status, .unsupportedKind)
        do {
            _ = try await MemoryService(database: indexed.database, access: .tools).meaningSearch("shipping")
            XCTFail("Quick search is only available on the desktop")
        } catch is DaymarkError {}
    }
}
