import XCTest
@testable import DaymarkCore

final class BriefReviewMemoryTests: XCTestCase {
    private struct Fixture {
        let db: Database
        let memory: MemoryService
        let review: BriefReading
        let requirement: UUID
        let project: Project
        let other: Project
        let entry: MemoryEntry
        let query: String
        func search(_ id: UUID? = nil) async throws -> BriefEvidence {
            try await memory.briefEvidence(review, requirement: requirement, query: query, project: id ?? project.id)
        }
    }

    private func fixture(repeated: Bool = false, missing: Bool = false) throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("lookup.sqlite"))
        let project = Project(name: "Studio A"), other = Project(name: "Studio B")
        try db.save(project)
        try db.save(other)
        let memory = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .statements]
        policy.embedding = .init(provider: .off)
        try memory.configure(policy)
        let quote = "The caption for Tidal Floor was approved in the first print."
        let entry = try MemoryEntry(subject: "Tidal Floor", predicate: "has owner", object: "Hana",
                                    category: .decision, details: quote, projectID: project.id)
        try memory.add(entry)
        try memory.add(MemoryEntry(subject: "Tidal Floor", predicate: "has owner", object: "Other curator",
                                   category: .decision, details: "OTHER-STUDIO-ONLY", projectID: other.id))
        let request = BriefRequirement(text: "Find the caption for Tidal Floor")
        let body = missing ? "A different work" : repeated ? quote + "\n" + quote : "Gallery labels\n" + quote
        let brief = try BriefReview(title: "Local private instructions", draft: .written(body), requirements: [request])
        let review = try BriefReviewService(database: db).create(brief)
        return Fixture(db: db, memory: memory, review: review, requirement: request.id, project: project,
                       other: other, entry: entry, query: "Tidal Floor")
    }

    func testCurrentProjectPassagesMakeSuggestionsWithoutChecksLogsOrCopies() async throws {
        let setup = try fixture()
        let output = try await setup.search()
        try setup.memory.validateBriefEvidence(output, reading: setup.review)
        XCTAssertFalse(output.matches.isEmpty)
        XCTAssertTrue(output.matches.allSatisfy { $0.fact.project == setup.project.id })
        XCTAssertFalse(output.matches.contains { $0.evidence.quote.contains("OTHER-STUDIO-ONLY") })
        let hit = try XCTUnwrap(output.matches.first { $0.evidence.quote == setup.entry.details })
        let found = (setup.review.text! as NSString).range(of: setup.entry.details)
        XCTAssertEqual(hit.position, .unique(found))
        XCTAssertEqual(try setup.db.get(BriefReview.self, id: setup.review.id), setup.review.review)
        XCTAssertTrue(try setup.memory.receipts().isEmpty)
        XCTAssertEqual(setup.review.counts.missing, 1)
        let linked = try BriefReviewService(database: setup.db).revise(setup.review, .link(setup.requirement, range: found))
        XCTAssertEqual(linked.counts.checked, 0)
        XCTAssertThrowsError(try setup.memory.validateBriefEvidence(output, reading: setup.review))
        do {
            _ = try await setup.memory.briefEvidence(linked, requirement: setup.requirement, query: setup.query, project: setup.project.id)
            XCTFail("A linked row cannot pretend to be a missing one.")
        } catch { }
    }

    func testRepeatedOrUnavailableWordingIsNeverPositionedByGuessing() async throws {
        for repeated in [true, false] {
            let setup = try fixture(repeated: repeated, missing: !repeated)
            let result = try await setup.search()
            let hit = try XCTUnwrap(result.matches.first { $0.evidence.quote == setup.entry.details })
            XCTAssertEqual(hit.position, repeated ? .repeated : .absent)
        }
    }

    func testWithdrawnSourceAndArchivedProjectInvalidateReview() async throws {
        let setup = try fixture()
        let evidence = try await setup.search()
        var permissions = try MemoryPolicy.current(setup.db)
        permissions = permissions.excluding(MemorySourceKey(setup.entry))
        try setup.memory.configure(permissions)
        XCTAssertThrowsError(try setup.memory.validateBriefEvidence(evidence, reading: setup.review))
        let after = try await setup.search()
        XCTAssertTrue(after.matches.allSatisfy { $0.evidence.source.id != setup.entry.id })
        var archived = setup.project
        archived.archived = true
        try setup.db.save(archived)
        XCTAssertThrowsError(try setup.memory.validateBriefEvidence(after, reading: setup.review))
        for id in [archived.id, UUID()] {
            do {
                _ = try await setup.search(id)
                XCTFail("An invalid project cannot fall back to the workspace.")
            } catch { }
        }
    }

    func testOnlyDesktopMaySearchAndConflictsRemainVisible() async throws {
        let setup = try fixture()
        try setup.memory.add(MemoryEntry(subject: "Tidal Floor", predicate: "has owner", object: "Jisoo",
                                         category: .decision, details: "Replacement label", projectID: setup.project.id))
        let result = try await setup.search()
        XCTAssertEqual(result.matches.filter(\.conflicting).count, 2)
        var policy = try MemoryPolicy.current(setup.db)
        policy.allowTools = true
        try setup.memory.configure(policy)
        let agent = MemoryService(database: setup.db, access: .tools)
        do {
            _ = try await agent.briefEvidence(setup.review, requirement: setup.requirement, query: setup.query, project: setup.project.id)
            XCTFail("Tool clients must never receive private requirement evidence.")
        } catch { }
        do {
            _ = try await setup.memory.briefEvidence(setup.review, requirement: setup.requirement,
                                                     query: "password: example", project: setup.project.id)
            XCTFail("Credential-like queries must be blocked.")
        } catch { }
    }
}
