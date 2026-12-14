import XCTest
@testable import DaymarkCore

final class MemoryOriginsTests: XCTestCase {
    private func workspace(count: Int = 4) throws -> (MemoryService, MemoryFact, [Note]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("Sources.sqlite"))
        let service = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.allowTools = true
        policy.providers = [.library, .statements]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        let notes = (0..<count).map { Note(title: "Account \($0)", body: "Tern uses Birch.") }
        for note in notes { try database.save(note) }
        let fact = try XCTUnwrap(service.timeline().first { $0.statement == "Tern uses Birch" })
        return (service, fact, notes)
    }

    func testARepeatedStatementIsNotIndependentEvidence() async throws {
        let (memory, fact, _) = try workspace()
        var draft = try memory.sourceOrigins(fact)
        let ids = draft.passages.map(\.id)
        XCTAssertEqual(draft.matching(ids[0]).count, 3)
        XCTAssertEqual(draft.summary.unresolved, 4)
        try draft.mark(ids[0], as: .firsthand)
        try draft.mark(ids[1], as: .copied([ids[0]]))
        try draft.mark(ids[2], as: .copied([ids[0], ids[1]]))
        try draft.mark(ids[3], as: .copied([ids[2]]))
        XCTAssertEqual(draft.roots(of: ids[3])?.map(\.id), [ids[0]])
        XCTAssertEqual(draft.summary, .init(firsthand: 1, traced: 4, unresolved: 0))
        let first = try await memory.retrieve(.init("Tern uses Birch"))
        let selection = try XCTUnwrap(first.receipt.selections.first { $0.id == fact.id })
        XCTAssertFalse(selection.reasons.contains("Multiple sources"))
        let index = try memory.synchronize().index.generation
        try memory.saveOrigins(draft)
        XCTAssertEqual(try memory.synchronize().index.generation, index)
        let updated = try memory.fact(fact.id)
        XCTAssertEqual(updated.origins, draft.summary)
        XCTAssertEqual(updated.trust, fact.trust)
        XCTAssertEqual(updated.revision, fact.revision)
        let check = try memory.checkReceipt(first.receipt.id)
        XCTAssertEqual(check.items.first { $0.fact?.id == fact.id }?.status, .revised)
        let after = try await memory.retrieve(.init("Tern uses Birch"))
        XCTAssertFalse(after.receipt.selections.first { $0.id == fact.id }?.reasons.contains("Multiple reviewed origins") ?? true)
        var second = try memory.sourceOrigins(updated)
        try second.mark(ids[1], as: .firsthand)
        XCTAssertEqual(Set(second.roots(of: ids[3])?.map(\.id) ?? []), Set(ids.prefix(2)))
        try memory.saveOrigins(second)
        let next = try await memory.retrieve(.init("Tern uses Birch"))
        XCTAssertTrue(try XCTUnwrap(next.receipt.selections.first { $0.id == fact.id }).reasons.contains("Multiple reviewed origins"))
        XCTAssertTrue(next.context.contains(#""reviewedFirsthandRecords":2"#))
        XCTAssertEqual(try memory.fact(fact.id).trust, .inference)
        XCTAssertEqual(try memory.database.all(MemoryOriginReview.self).count, 1)
    }

    func testCyclesMissingParentsAndHiddenSources() throws {
        let (memory, fact, notes) = try workspace()
        var draft = try memory.sourceOrigins(fact)
        let ids = draft.passages.map(\.id)
        XCTAssertThrowsError(try draft.mark(ids[0], as: .copied([ids[0]])))
        XCTAssertThrowsError(try draft.mark(ids[0], as: .copied([ids[1], ids[1]])))
        XCTAssertThrowsError(try draft.mark(ids[0], as: .copied(["unknown"])))
        try draft.mark(ids[0], as: .firsthand)
        try draft.mark(ids[1], as: .copied([ids[0]]))
        try draft.mark(ids[2], as: .copied([ids[1], ids[3]]))
        XCTAssertNil(draft.roots(of: ids[2]))
        XCTAssertThrowsError(try draft.mark(ids[0], as: .copied([ids[2]])))
        try draft.mark(ids[3], as: .firsthand)
        try memory.saveOrigins(draft)
        var hidden = try XCTUnwrap(notes.first { $0.id == draft.passages[0].source.id })
        hidden.tags = ["private"]
        try memory.database.save(hidden)
        let current = try memory.fact(fact.id)
        let latest = try memory.sourceOrigins(current)
        XCTAssertEqual(current.evidenceCount, 3)
        XCTAssertNil(latest.passage(ids[0]))
        XCTAssertNil(latest.choices[ids[1]])
        XCTAssertNil(latest.roots(of: ids[2]))
        XCTAssertEqual(current.origins?.firsthand, 1)
        XCTAssertEqual(latest.summary.unresolved, 2)
        XCTAssertThrowsError(try memory.saveOrigins(draft))
        let json = String(decoding: try Database.encoder().encode(memory.database.all(MemoryOriginReview.self)), as: UTF8.self)
        for secret in ["Birch", "Tern", "Account", hidden.id.uuidString] { XCTAssertFalse(json.contains(secret)) }
    }

    func testChangesInvalidateAttributionAndConcurrentSave() throws {
        let (memory, fact, _) = try workspace(count: 3)
        let db = try Database(url: memory.database.url)
        let other = MemoryService(database: db)
        let tools = MemoryService(database: db, access: .tools)
        var draft = try memory.sourceOrigins(fact)
        var rival = try other.sourceOrigins(fact)
        XCTAssertThrowsError(try tools.sourceOrigins(fact))
        XCTAssertThrowsError(try tools.saveOrigins(rival))
        let ids = draft.passages.map(\.id)
        try draft.mark(ids[0], as: .copied([ids[1]]))
        try rival.mark(ids[0], as: .copied([ids[2]]))
        try other.saveOrigins(rival)
        // No change in firsthand totals. The row version still matters.
        XCTAssertThrowsError(try memory.saveOrigins(draft))
        _ = try memory.synchronize(rebuild: true)
        let fresh = try memory.sourceOrigins(memory.fact(fact.id))
        XCTAssertEqual(fresh.choices[ids[0]], .copied([ids[2]]))
        var revised = try XCTUnwrap(db.get(Note.self, id: fresh.passages[2].source.id))
        revised.body += "\nA new line."
        try db.save(revised)
        let later = try memory.sourceOrigins(memory.fact(fact.id))
        XCTAssertNil(later.choices[ids[0]])
        XCTAssertThrowsError(try memory.saveOrigins(fresh))
    }

    func testReviewBeyondFactPreviewAndReset() throws {
        let (service, fact, _) = try workspace(count: 18)
        var draft = try service.sourceOrigins(fact)
        XCTAssertEqual(draft.passages.count, 18)
        XCTAssertEqual(fact.evidence.count, 12)
        let ids = draft.passages.map(\.id)
        for id in ids { try draft.mark(id, as: .firsthand) }
        try service.saveOrigins(draft)
        let latest = try service.fact(fact.id)
        XCTAssertEqual(latest.origins?.firsthand, 18)
        var reset = try service.sourceOrigins(latest)
        for id in ids { try reset.mark(id, as: nil) }
        try service.saveOrigins(reset)
        XCTAssertNil(try service.fact(fact.id).origins)
    }
}
