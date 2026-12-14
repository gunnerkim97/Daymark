import XCTest
@testable import DaymarkCore

final class MemoryImpactTests: XCTestCase {
    private func fixture(_ restriction: UUID? = nil) throws -> MemoryService {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("Impact.sqlite"))
        let memory = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.providers = [.projects, .library, .statements]
        policy.enabled = true
        policy.allowTools = true
        policy.embedding = .init(provider: .off)
        policy.toolProjectID = restriction
        try memory.configure(policy)
        return memory
    }

    private func stock(_ material: String, in project: UUID? = nil) throws -> MemoryEntry {
        try MemoryEntry(subject: "Studio", predicate: "uses storage", object: material,
                        category: .decision, projectID: project)
    }

    func testReverseLookupSkipsOrdinarySearchAndTracksChangedPosition() async throws {
        let s = try fixture()
        try s.add(stock("Linen"))
        let a = try await s.retrieve(.init("Studio", session: true))
        let fact = try XCTUnwrap(a.facts.first)
        let query = try await s.retrieve(.init("Studio"))
        let second = try await s.retrieve(.init("Studio", session: true))
        XCTAssertEqual(try s.affectedSessions(factID: fact.id).items.map(\.id), [second.receipt.id, a.receipt.id])
        let page = try s.affectedSessions(factID: fact.id, limit: 1)
        XCTAssertEqual(page.next, second.receipt.id)
        XCTAssertEqual(page.items.first?.positions, [1])
        let continuation = try s.affectedSessions(factID: fact.id, after: page.next)
        XCTAssertEqual(continuation.items.map(\.id), [a.receipt.id])
        XCTAssertNil(continuation.next)
        XCTAssertThrowsError(try s.affectedSessions(after: query.receipt.id))
        XCTAssertThrowsError(try s.affectedSessions(limit: 0))
        XCTAssertThrowsError(try s.affectedSessions(limit: 33))
        let initial = try XCTUnwrap(page.items.first)
        XCTAssertTrue(initial.changes.isEmpty)
        XCTAssertThrowsError(try s.reviewImpact(initial, reviewed: true))
        try s.add(stock("Cotton"))
        let changed = try s.affectedSessions(factID: fact.id)
        XCTAssertEqual(changed.pending, 2)
        XCTAssertEqual(changed.items.first?.conflicts, 1)
        XCTAssertEqual(changed.items.first?.changes.first?.status, .newConflict)
        XCTAssertEqual(try s.receipts().count, 3)
    }

    func testReviewSurvivesRelaunchAndReopensWhenCorrectionChangesAgain() async throws {
        let s = try fixture()
        try s.add(stock("Vellum"))
        let first = try await s.retrieve(.init("Studio", session: true))
        let original = try XCTUnwrap(first.facts.first)
        try s.correct(original, object: "Pulp", details: "First change")
        let changed = try XCTUnwrap(s.affectedSessions(factID: original.id).items.first)
        XCTAssertEqual(changed.changes.map(\.status), [.replaced])
        XCTAssertEqual(try s.impactDetail(changed).items.first?.fact?.object.name, "Pulp")
        try s.reviewImpact(changed, reviewed: true)
        XCTAssertThrowsError(try s.impactDetail(changed))
        let other = MemoryService(database: try Database(url: s.database.url))
        let seen = try XCTUnwrap(other.affectedSessions().items.first)
        XCTAssertTrue(seen.reviewed)
        XCTAssertFalse(seen.needsReview)
        XCTAssertThrowsError(try s.reviewImpact(changed, reviewed: true))
        try other.reviewImpact(seen, reviewed: false)
        XCTAssertEqual(try s.affectedSessions().pending, 1)
        XCTAssertThrowsError(try s.reviewImpact(changed, reviewed: true))
        let current = try XCTUnwrap(s.affectedSessions().items.first)
        try s.reviewImpact(current, reviewed: true)
        let reviewed = try XCTUnwrap(other.affectedSessions().items.first)
        let replacement = try XCTUnwrap(s.checkReceipt(first.receipt.id).items.first?.fact)
        try s.correct(replacement, object: "Recycled pulp", details: "Final change")
        XCTAssertThrowsError(try other.impactDetail(reviewed))
        XCTAssertThrowsError(try other.reviewImpact(reviewed, reviewed: false))
        let latest = try XCTUnwrap(other.affectedSessions().items.first)
        XCTAssertTrue(latest.needsReview)
        XCTAssertEqual(latest.changes.map(\.status), [.replaced])
        XCTAssertTrue(try s.affectedSessions(factID: replacement.id).items.isEmpty)
    }

    func testScopeCannotBeProbedThroughFiltersCursorsOrDesktopReview() async throws {
        let a = Project(name: "Approved"), b = Project(name: "Personal")
        let s = try fixture(a.id)
        try s.database.save(a)
        try s.database.save(b)
        try s.add(stock("Shell", in: a.id))
        try s.add(stock("Confidential", in: b.id))
        let local = try await s.retrieve(.init("Studio", project: a.id, session: true))
        let foreign = try await s.retrieve(.init("Studio", project: b.id, session: true))
        let mixed = try await s.retrieve(.init("Studio", session: true))
        let privateID = try XCTUnwrap(foreign.facts.first?.id)
        let tools = MemoryService(database: s.database, access: .tools)
        XCTAssertEqual(try tools.affectedSessions().items.map(\.id), [local.receipt.id])
        XCTAssertThrowsError(try tools.affectedSessions(project: b.id))
        XCTAssertThrowsError(try tools.affectedSessions(after: foreign.receipt.id))
        XCTAssertThrowsError(try tools.affectedSessions(after: mixed.receipt.id))
        XCTAssertThrowsError(try tools.affectedSessions(factID: privateID))
        try s.add(stock("Coated", in: a.id))
        let review = try XCTUnwrap(s.affectedSessions(project: a.id).items.first)
        XCTAssertTrue(review.needsReview)
        try s.reviewImpact(review, reviewed: true)
        XCTAssertTrue(try s.affectedSessions(project: a.id).items[0].reviewed)
        let remote = try XCTUnwrap(tools.affectedSessions().items.first)
        XCTAssertFalse(remote.reviewed)
        XCTAssertThrowsError(try tools.impactDetail(review))
        XCTAssertThrowsError(try s.impactDetail(remote))
        XCTAssertThrowsError(try tools.reviewImpact(remote, reviewed: true))
        XCTAssertThrowsError(try s.reviewImpact(remote, reviewed: true))
        var policy = try MemoryPolicy.current(s.database)
        policy.allowTools = false
        try s.configure(policy)
        XCTAssertThrowsError(try tools.affectedSessions())
        XCTAssertTrue(try s.affectedSessions().items.isEmpty)
    }

    func testDeletedEvidenceOnlyLeavesPositionsAndReviewDataHasNoSourceText() async throws {
        let s = try fixture()
        let entry = try stock("Private paper")
        try s.add(entry)
        let initial = try await s.retrieve(.init("Studio", session: true))
        let original = try XCTUnwrap(initial.facts.first)
        try s.database.delete(MemoryEntry.self, id: entry.id)
        let missing = try XCTUnwrap(s.affectedSessions().items.first)
        XCTAssertEqual(missing.unavailable, 1)
        XCTAssertEqual(missing.changes.first?.id, 1)
        XCTAssertTrue(missing.positions.isEmpty)
        XCTAssertThrowsError(try s.affectedSessions(factID: original.id))
        try s.reviewImpact(missing, reviewed: true)
        let db = try MemoryCatalog(s.database)
        let saved = try db.values("SELECT receipt || token || digest FROM impactReviews")
        XCTAssertEqual(saved.count, 1)
        let text = saved.joined()
        for content in ["Private paper", original.id, "Studio", entry.id.uuidString] {
            XCTAssertFalse(text.contains(content))
        }
        _ = try s.synchronize(rebuild: true)
        XCTAssertEqual(try db.count("SELECT COUNT(*) FROM impactReviews"), 0)
    }
}
