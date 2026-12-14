import XCTest
@testable import DaymarkCore

final class MemoryStorageTests: XCTestCase {
    private func open() throws -> MemoryService {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return MemoryService(database: try Database(url: dir.appendingPathComponent("Storage.sqlite")))
    }

    func testDisabledStorageDoesNotStartIndexingOrExposeText() throws {
        let service = try open()
        let db = service.database
        let document = try MemoryFile(name: "Hidden title", text: "Keep this passage private")
        let entry = try MemoryEntry(subject: "Rare label", predicate: "uses", object: "secret pen", category: .semantic)
        try db.save(document)
        try db.save(entry)
        let documentBytes = try XCTUnwrap(db.memoryRow(.init(document))).data
        let copies = try service.savedCopies()
        XCTAssertEqual(copies.map(\.kind), [.entry, .document])
        let listing = String(reflecting: copies)
        for hidden in ["Hidden title", "Keep this passage private", "Rare label", "secret pen"] {
            XCTAssertFalse(listing.contains(hidden))
        }
        let copy = try XCTUnwrap(copies.first)
        for access in [MemoryAccess.tools, .assistant] {
            let unauthorized = MemoryService(database: db, access: access)
            XCTAssertThrowsError(try unauthorized.savedCopies())
            XCTAssertThrowsError(try unauthorized.deleteSavedCopy(copy))
        }
        XCTAssertEqual(try service.savedCopies(relatedTo: .init(entry)), [copy])
        try service.deleteSavedCopy(copy)
        XCTAssertThrowsError(try service.deleteSavedCopy(copy))
        XCTAssertNil(try db.get(MemoryEntry.self, id: entry.id))
        XCTAssertEqual(try db.memoryRow(.init(document))?.data, documentBytes)
        XCTAssertFalse(try MemoryPolicy.current(db).enabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: MemoryCatalog.directory(db).path))
    }

    func testSavedFileReplacementAndSameByteResaveInvalidateDeletion() throws {
        let service = try open()
        let db = service.database
        var document = try MemoryFile(name: "First", text: "A line")
        try db.save(document)
        let before = try XCTUnwrap(service.savedCopies(kind: .document).first)
        let elsewhere = try Database(url: db.url)
        try elsewhere.save(document)
        XCTAssertThrowsError(try service.deleteSavedCopy(before))
        let current = try XCTUnwrap(service.savedCopies().first)
        document.text = "A replacement"
        try elsewhere.save(document)
        XCTAssertThrowsError(try service.deleteSavedCopy(current))
        let after = try XCTUnwrap(service.savedCopies().first)
        try service.deleteSavedCopy(after)
        XCTAssertTrue(try service.savedCopies().isEmpty)
    }

    func testCorrectionCanBeDeletedAfterExclusionWithoutRestoringAccess() throws {
        let service = try open()
        let db = service.database
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements, .library]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        let original = Note(title: "Supplies", body: "Studio uses Ivory.")
        try db.save(original)
        let originalBytes = try XCTUnwrap(db.memoryRow(.init(original))).data
        let claim = try XCTUnwrap(service.timeline().first { $0.subject.name == "Studio" && $0.object.name == "Ivory" })
        let correction = try service.correct(claim, object: "Chalk", details: "Palette revision")
        try service.configure(MemoryPolicy.current(db).excluding(.init(original)))
        XCTAssertThrowsError(try service.sourceDetail(.init(correction)))
        let copy = try XCTUnwrap(service.savedCopies(kind: .correction, relatedTo: .init(original)).first)
        XCTAssertEqual(copy.key, .init(correction))
        XCTAssertEqual(copy.origin, .init(original))
        XCTAssertFalse(String(reflecting: copy).contains("Studio"))
        try service.deleteSavedCopy(copy)
        XCTAssertTrue(try service.savedCopies(relatedTo: .init(original)).isEmpty)
        XCTAssertEqual(try db.memoryRow(.init(original))?.data, originalBytes)
        XCTAssertTrue(try MemoryPolicy.current(db).exclusions.contains(.init(original)))
        XCTAssertTrue(try service.timeline().isEmpty)
    }

    func testStoragePagesAndWorkerCategoriesAreIndependent() throws {
        let service = try open()
        for i in 0..<25 {
            let role: MemoryOrigin = [.worker, .model, .person][i % 3]
            let entry = try MemoryEntry(subject: "Sheet", predicate: "shows", object: "Column \(i)",
                                        category: .semantic, method: role)
            try service.database.save(entry)
        }
        let first = try service.savedCopies(limit: 12)
        let next = try service.savedCopies(limit: 12, offset: 12)
        XCTAssertEqual(first.count, 12)
        XCTAssertEqual(next.count, 12)
        XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: next.map(\.id)))
        XCTAssertEqual(try service.savedCopies(kind: .handoff).count, 9)
        XCTAssertEqual(try service.savedCopies(kind: .suggestion).count, 8)
        XCTAssertEqual(try service.savedCopies(kind: .entry).count, 8)
        XCTAssertEqual(try service.savedCopies(limit: 12, offset: 24).count, 1)
    }
}
