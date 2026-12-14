import XCTest
@testable import DaymarkCore

final class MemoryTermUpgradeTests: XCTestCase {
    private func setup() throws -> (MemoryService, MemoryCatalog) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Labels.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        return (service, try MemoryCatalog(db))
    }

    private func markOld(_ catalog: MemoryCatalog) throws {
        let state = try XCTUnwrap(catalog.state())
        let data = try JSONEncoder().encode(state)
        var body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        body.removeValue(forKey: "terms")
        let old = try JSONSerialization.data(withJSONObject: body)
        try catalog.db.memoryQuery("UPDATE checkpoint SET body=? WHERE id=1", [String(decoding: old, as: UTF8.self)])
        XCTAssertNil(try catalog.state()?.terms)
    }

    func testUpgradingOldCatalogReanalyzesOnceWithoutLosingReceipts() async throws {
        let (service, catalog) = try setup()
        let primary = Note(title: "Stock", body: "Use CR-51 on this crate.")
        try service.database.save(primary)
        try service.database.save(Note(title: "Other", body: "The alternative is CR-51-010."))
        let reply = try await service.retrieve(.init("CR-51"))
        XCTAssertEqual(reply.facts.first?.evidence.first?.source.id, primary.id)
        let first = try catalog.index.stats()
        try markOld(catalog)
        let next = MemoryService(database: try Database(url: service.database.url))
        let replay = try next.explain(reply.receipt.id)
        XCTAssertEqual(replay.context, reply.context)
        let upgraded = try catalog.index.stats()
        XCTAssertEqual(upgraded.edges, first.edges)
        XCTAssertGreaterThan(upgraded.generation, first.generation)
        XCTAssertEqual(try catalog.state()?.terms, MemoryCatalog.lexicalVersion)
        XCTAssertEqual(try catalog.state()?.affected, 0)
        XCTAssertEqual(try catalog.state()?.indexed, 0)
        _ = try next.synchronize()
        XCTAssertEqual(try catalog.index.stats().generation, upgraded.generation)
        XCTAssertEqual(try next.explain(reply.receipt.id).context, reply.context)
    }

    func testConcurrentRevocationOutranksTermMigration() async throws {
        let (service, catalog) = try setup()
        let privateNote = Note(title: "Stock", body: "Use YY_45 in the studio.")
        try service.database.save(privateNote)
        let reply = try await service.retrieve(.init("YY_45"))
        XCTAssertFalse(reply.context.isEmpty)
        try markOld(catalog)
        let next = MemoryService(database: try Database(url: service.database.url))
        try next.configure(MemoryPolicy.current(next.database).excluding(.init(privateNote)))
        XCTAssertThrowsError(try service.explain(reply.receipt.id))
        let restricted = try await service.retrieve(.init("YY_45"))
        XCTAssertTrue(restricted.context.isEmpty)
        XCTAssertEqual(try catalog.index.stats().edges, 0)
        XCTAssertEqual(try catalog.state()?.terms, MemoryCatalog.lexicalVersion)
    }
}
