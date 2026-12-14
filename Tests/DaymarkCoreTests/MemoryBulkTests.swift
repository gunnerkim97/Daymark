import XCTest
@testable import DaymarkCore

final class MemoryBulkTests: XCTestCase {
    private func open() throws -> (MemoryService, MemoryCatalog) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Dense.sqlite"))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .off)
        let service = MemoryService(database: db)
        try service.configure(policy)
        return (service, try MemoryCatalog(db))
    }

    func testInterruptedBulkProjectionRestoresCatalogAndReconcilesRustGeneration() throws {
        let (service, store) = try open()
        let original = Note(title: "Typography", body: "Studio uses Linden.")
        try service.database.save(original)
        let expected = try service.timeline().map(\.id).sorted()
        XCTAssertFalse(expected.isEmpty)
        let snapshot = try XCTUnwrap(store.state())
        let schema = "SELECT name FROM sqlite_master WHERE type='index' ORDER BY name"
        let indexes = try store.values(schema)
        XCTAssertTrue(indexes.contains("endpoints"))
        XCTAssertThrowsError(try store.db.transaction {
            try store.wipe()
            try store.deferLookupIndexes()
            XCTAssertFalse(try store.values(schema).contains("endpoints"))
            XCTAssertEqual(try store.count("SELECT count(*) FROM facts"), 0)
            throw CancellationError()
        })
        XCTAssertEqual(try store.values(schema), indexes)
        XCTAssertEqual(try store.values("SELECT id FROM facts ORDER BY id"), expected)
        XCTAssertEqual(try store.state()?.generation, snapshot.generation)
        XCTAssertTrue(try store.index.stats().generation != snapshot.generation)
        let second = MemoryService(database: try Database(url: service.database.url))
        XCTAssertEqual(try second.timeline().map(\.id).sorted(), expected)
        XCTAssertEqual(try store.state()?.generation, try store.index.stats().generation)
        XCTAssertEqual(try store.index.stats().edges, expected.count)
    }

    func testBulkIndexesAreRestoredByteForByteAndAnOlderConnectionCanReadThem() throws {
        let (service, store) = try open()
        let second = try MemoryCatalog(service.database)
        let indexes = "SELECT sql FROM sqlite_master WHERE type='index' AND sql IS NOT NULL ORDER BY name"
        let before = try second.values(indexes)
        XCTAssertTrue(before.count >= 9)
        try store.db.transaction {
            try store.deferLookupIndexes()
            XCTAssertEqual(try store.values(indexes).count, before.count - 9)
            XCTAssertEqual(try second.values(indexes), before)
            try store.restoreLookupIndexes()
        }
        XCTAssertEqual(try store.values(indexes), before)
        XCTAssertEqual(try second.values(indexes), before)
        XCTAssertEqual(try second.values("PRAGMA integrity_check"), ["ok"])
    }
}
