import XCTest
@testable import DaymarkCore

final class MemoryStampTests: XCTestCase {
    private func open() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Counts.sqlite"))
    }

    private func stamp(_ db: Database) throws -> MemoryStamp {
        try db.memoryRead {
            // Acquire the same pinned SQLite snapshot as the scope lookup.
            _ = try MemoryPolicy.current(db)
            return try XCTUnwrap(db.memoryCounts([Note.kind])[Note.kind])
        }
    }

    func testOwnWritesReplacementsDeletesAndRollback() throws {
        let db = try open()
        let draft = Note(title: "Share", body: "First")
        XCTAssertEqual(try stamp(db), .empty)
        try db.save(draft)
        let saved = try stamp(db)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(try stamp(db), saved)
        try db.save(draft)
        let latest = try stamp(db)
        XCTAssertGreaterThan(latest.latest, saved.latest)
        XCTAssertEqual(latest.count, 1)
        XCTAssertThrowsError(try db.transaction {
            try db.delete(Note.self, id: draft.id)
            XCTAssertEqual(try stamp(db), .empty)
            XCTAssertThrowsError(try db.transaction {
                try db.save(draft)
                XCTAssertGreaterThan(try stamp(db).latest, latest.latest)
                throw CancellationError()
            })
            XCTAssertEqual(try stamp(db), .empty)
            throw CancellationError()
        })
        XCTAssertEqual(try stamp(db), latest)
        try db.delete(Note.self, id: draft.id)
        XCTAssertEqual(try stamp(db), .empty)
    }

    func testSecondWriterDuringPinnedSnapshotAndOlderRowDeletion() throws {
        let db = try open()
        let writer = try Database(url: db.url)
        let oldest = Note(title: "A", body: "First row")
        var recent = Note(title: "B", body: "Second row")
        try db.save(oldest)
        try db.save(recent)
        let baseline = try stamp(db)
        try db.memoryRead {
            XCTAssertEqual(try stamp(db), baseline)
            try writer.delete(Note.self, id: oldest.id)
            XCTAssertEqual(try stamp(db), baseline)
        }
        let after = try stamp(db)
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after.latest, baseline.latest)
        for iteration in 0..<30 {
            recent.body = "Revision \(iteration)"
            let before = try stamp(db)
            try db.memoryRead {
                _ = try db.get(Note.self, id: recent.id)
                try writer.save(recent)
                XCTAssertEqual(try stamp(db), before)
            }
            let current = try stamp(db)
            XCTAssertGreaterThan(current.latest, before.latest)
            XCTAssertEqual(current, try stamp(writer))
        }
        try writer.delete(Note.self, id: recent.id)
        XCTAssertEqual(try stamp(db), .empty)
    }

    func testAnotherClientRevokesWhileReceiptsAreWarm() async throws {
        let db = try open()
        let service = MemoryService(database: db)
        let writer = try Database(url: db.url)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        let a = Note(title: "Sketch", body: "Pavilion uses Birch.")
        let b = Note(title: "Tools", body: "Shed uses Teak.")
        try writer.save(a)
        try writer.save(b)
        let initial = try await service.retrieve(.init("Birch"))
        let claim = try XCTUnwrap(initial.facts.first)
        for _ in 0..<3 { _ = try service.explain(initial.receipt.id) }
        try writer.delete(Note.self, id: a.id)
        // A source edit preserves the receipt but cannot replay that
        // source. A policy change below invalidates the receipt itself.
        let replay = try service.explain(initial.receipt.id)
        XCTAssertTrue(replay.facts.isEmpty)
        XCTAssertEqual(replay.context, "")
        XCTAssertThrowsError(try service.fact(claim.id))
        let second = try await service.retrieve(.init("Teak"))
        XCTAssertEqual(second.facts.first?.evidence.first?.source.id, b.id)
        try MemoryService(database: writer).configure(MemoryPolicy.current(writer).excluding(.init(b)))
        XCTAssertThrowsError(try service.explain(second.receipt.id))
        XCTAssertTrue(try service.timeline().isEmpty)
    }
}
