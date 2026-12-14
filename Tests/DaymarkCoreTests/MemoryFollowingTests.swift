import XCTest
@testable import DaymarkCore

final class MemoryFollowingTests: XCTestCase {
    private func make() throws -> MemoryService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let service = MemoryService(database: try Database(url: folder.appendingPathComponent("Follow.sqlite")))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements, .projects, .library]
        policy.allowTools = true
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        return service
    }

    private func add(_ service: MemoryService, _ name: String, _ value: String, project: UUID? = nil) throws -> MemoryEntry {
        let row = try MemoryEntry(subject: name, predicate: "uses storage", object: value,
                                  category: .decision, details: "Keep inside the temperature-controlled cabinet.",
                                  projectID: project)
        try service.add(row)
        return row
    }

    private func fails(_ action: () async throws -> Void) async -> Bool {
        do { try await action(); return false } catch { return true }
    }

    func testFollowAnEmptySearchUntilNewEvidenceAppears() async throws {
        let service = try make()
        let proposal = try await service.checkFollow("   Gallery \n  Inks  ")
        XCTAssertEqual(proposal.question, "Gallery Inks")
        XCTAssertTrue(proposal.rows.isEmpty)
        XCTAssertEqual(proposal.reset, .first)
        XCTAssertTrue(try service.following().isEmpty)
        let saved = try service.acceptFollow(proposal)
        XCTAssertEqual(try service.following(), [saved])
        XCTAssertThrowsError(try service.acceptFollow(proposal))
        _ = try add(service, "Gallery Inks", "Box 4")
        let reopened = MemoryService(database: try Database(url: service.database.url))
        let revised = try await reopened.checkFollow(saved)
        XCTAssertEqual(revised.rows.map(\.difference), [.arrived])
        XCTAssertEqual(revised.changed, 1)
        XCTAssertTrue(revised.left.isEmpty)
        XCTAssertEqual(try service.following(), [saved])
        let updated = try reopened.acceptFollow(revised)
        XCTAssertNotEqual(saved.version, updated.version)
        XCTAssertEqual(saved.id, updated.id)
        let settled = try await service.checkFollow(updated)
        XCTAssertEqual(settled.rows.map(\.difference), [.unchanged])
        XCTAssertEqual(settled.changed, 0)
        XCTAssertTrue(try service.receipts().isEmpty)
        XCTAssertThrowsError(try service.stopFollowing(saved))
        try service.stopFollowing(updated)
        XCTAssertTrue(try service.savedFollows().isEmpty)
        XCTAssertThrowsError(try service.validateFollow(settled))
    }

    func testNewAndClearedConflictWithoutOldTextInSavedQuestion() async throws {
        let service = try make()
        _ = try add(service, "Indigo", "SEALED_ARCHIVE")
        let first = try await service.checkFollow("Indigo")
        let saved = try service.acceptFollow(first)
        let data = try JSONEncoder().encode(saved)
        let raw = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(raw.contains("SEALED_ARCHIVE"))
        XCTAssertFalse(raw.contains("temperature-controlled"))
        let original = try XCTUnwrap(first.rows.first)
        XCTAssertFalse(raw.contains(original.id))
        XCTAssertFalse(raw.contains(original.fact.revision))
        _ = try add(service, "Indigo", "Window")
        let conflict = try await service.checkFollow(saved)
        XCTAssertEqual(conflict.rows.first { $0.id == original.id }?.difference, .newConflict)
        XCTAssertEqual(conflict.conflicts, 2)
        let version = try service.acceptFollow(conflict)
        let other = try XCTUnwrap(conflict.rows.first { $0.id != original.id })
        try service.review(other.fact, as: .reject)
        let cleared = try await service.checkFollow(version)
        XCTAssertEqual(cleared.rows.map(\.difference), [.resolved])
        XCTAssertEqual(cleared.left, [other.position])
        XCTAssertFalse(cleared.briefing.context.contains("Window"))
        XCTAssertEqual(cleared.changed, 2)
    }

    func testTrustRevisionAndDisappearance() async throws {
        let service = try make()
        let record = try add(service, "Guide", "Catalog")
        let original = try await service.checkFollow("Guide")
        let first = try service.acceptFollow(original)
        let fact = try XCTUnwrap(original.rows.first?.fact)
        try service.review(fact, as: .confirm)
        let verified = try await service.checkFollow(first)
        XCTAssertEqual(verified.rows.map(\.difference), [.revised])
        let second = try service.acceptFollow(verified)
        try service.database.delete(MemoryEntry.self, id: record.id)
        let gone = try await service.checkFollow(second)
        XCTAssertEqual(gone.left, [1])
        XCTAssertTrue(gone.rows.isEmpty)
        XCTAssertEqual(gone.briefing.context, "")
    }

    func testGrantChangeHidesOldPositionsAndRejectsOpenReview() async throws {
        let service = try make()
        let record = try add(service, "Guide", "HIDDEN_AFTER_REVOCATION")
        let first = try await service.checkFollow("Guide")
        let saved = try service.acceptFollow(first)
        let open = try await service.checkFollow(saved)
        var policy = try MemoryPolicy.current(service.database)
        policy.exclusions.insert(MemorySourceKey(record))
        try service.configure(policy)
        XCTAssertThrowsError(try service.validateFollow(open))
        XCTAssertThrowsError(try service.acceptFollow(open))
        let reset = try await service.checkFollow(saved)
        XCTAssertEqual(reset.reset, .settings)
        XCTAssertTrue(reset.rows.isEmpty && reset.left.isEmpty)
        XCTAssertEqual(reset.changed, 0)
        XCTAssertEqual(try service.following(), [saved])
        let tools = MemoryService(database: service.database, access: .tools)
        XCTAssertThrowsError(try tools.savedFollows())
        XCTAssertThrowsError(try tools.following())
        XCTAssertThrowsError(try tools.validateFollow(reset))
        XCTAssertThrowsError(try tools.acceptFollow(reset))
        XCTAssertThrowsError(try tools.stopFollowing(saved))
        let blocked = await fails { _ = try await tools.checkFollow(saved) }
        XCTAssertTrue(blocked)
    }

    func testConcurrentReviewAndDuplicateQuestions() async throws {
        let service = try make()
        let other = MemoryService(database: try Database(url: service.database.url))
        let a = try await service.checkFollow("Archive")
        let b = try await other.checkFollow("archive")
        let old = try service.acceptFollow(a)
        XCTAssertThrowsError(try service.acceptFollow(a))
        XCTAssertThrowsError(try other.acceptFollow(b))
        let refresh = try await other.checkFollow(old)
        let change = try await service.checkFollow("택배  보관함", budget: .compact, replacing: old)
        XCTAssertEqual(change.reset, .question)
        let new = try service.acceptFollow(change)
        XCTAssertThrowsError(try other.acceptFollow(refresh))
        XCTAssertThrowsError(try other.validateFollow(refresh))
        XCTAssertEqual(try other.following(), [new])
        let stale = await fails { _ = try await other.checkFollow(old) }
        XCTAssertTrue(stale)
        let proposal = try await service.checkFollow("Archive")
        _ = try add(other, "Archive", "Linen")
        XCTAssertThrowsError(try service.acceptFollow(proposal))
    }

    func testProjectNeverWidensAndOrphanedQuestionCanBeDeleted() async throws {
        let service = try make()
        let a = Project(name: "Art"), b = Project(name: "Art")
        try service.database.save(a)
        try service.database.save(b)
        _ = try add(service, "Series", "Clay", project: a.id)
        _ = try add(service, "Series", "FOREIGN", project: b.id)
        let initial = try await service.checkFollow("Series", project: a.id, category: .decision)
        let saved = try service.acceptFollow(initial)
        XCTAssertTrue(try service.following().isEmpty)
        XCTAssertTrue(try service.following(project: b.id).isEmpty)
        XCTAssertEqual(try service.following(project: a.id), [saved])
        XCTAssertFalse(initial.briefing.context.contains("FOREIGN"))
        let moved = await fails { _ = try await service.checkFollow("Series", project: b.id, replacing: saved) }
        XCTAssertTrue(moved)
        try service.database.delete(Project.self, id: a.id)
        let lost = await fails { _ = try await service.checkFollow(saved) }
        XCTAssertTrue(lost)
        XCTAssertEqual(try service.savedFollows(), [saved])
        try service.stopFollowing(saved)
        XCTAssertTrue(try service.savedFollows().isEmpty)
    }
}
