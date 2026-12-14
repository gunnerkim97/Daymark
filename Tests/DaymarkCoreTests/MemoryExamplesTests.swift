import XCTest
@testable import DaymarkCore

final class MemoryExamplesTests: XCTestCase {
    private func start() throws -> (Database, MemoryService, UUID, UUID) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Examples.sqlite"))
        let service = MemoryService(database: db)
        let project = Project(name: "Coastal museum"), hidden = Project(name: "Unshared trip")
        for item in [project, hidden] { try db.save(item) }
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.allowTools = true
        policy.toolProjectID = project.id
        policy.providers = [.statements, .projects]
        policy.embedding = .init(provider: .appleEnglish)
        try service.configure(policy)
        let text = [
            "Repair the wooden frame of the seascape before the exhibition.",
            "Schedule a school visit to the exhibition at the new museum.",
            "Restore the water damage on the wooden frame of the painting.",
            "A bus will bring the school group to the museum entrance.",
            "Paint a fresh coat of lacquer on the old frame.",
            "Send a letter to the school inviting the children to the exhibition.",
            "An expired plan to restore the frame of the painting.",
            "SECRET loan to the museum of a similar painting in a wooden frame."
        ]
        for (i, item) in text.enumerated() {
            let record = try MemoryEntry(subject: "Plan \(i)", predicate: "requires", object: item,
                                         category: .semantic, details: item,
                                         projectID: i == 7 ? hidden.id : project.id,
                                         ends: i == 6 ? Date().addingTimeInterval(-300) : nil)
            try db.save(record)
        }
        return (db, service, project.id, hidden.id)
    }

    private func ids(_ service: MemoryService) throws -> [String] {
        let facts = try service.timeline(category: .semantic)
        return try (0..<8).map { i in try XCTUnwrap(facts.first { $0.subject.name == "Plan \(i)" }?.id) }
    }

    func testSharedSourceBeyondTwelvePreviewsStaysExcluded() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Origins.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library, .statements]
        policy.embedding = .init(provider: .appleEnglish)
        try service.configure(policy)
        let shared = Note(title: "Shared", body: "Harbor uses Cobalt.\nHarbor uses Linen.")
        try db.save(shared)
        let later = Date().addingTimeInterval(120)
        for i in 0..<13 {
            try db.save(MemoryEntry(subject: "Harbor", predicate: "uses", object: "Cobalt",
                                    category: .semantic, details: "Material \(i)", now: later))
        }
        for name in ["Slate", "Cotton"] {
            try db.save(MemoryEntry(subject: "Harbor", predicate: "uses", object: name, category: .semantic))
        }
        do { _ = try await service.embedLocally(batches: 20) }
        catch MemoryEmbeddingError.missingAssets { return }
        let rows = try service.timeline(filter: .current)
        func claim(_ name: String) throws -> MemoryFact {
            try XCTUnwrap(rows.first { $0.subject.name == "Harbor" && $0.object.name == name })
        }
        let cobalt = try claim("Cobalt"), linen = try claim("Linen")
        let slate = try claim("Slate"), cotton = try claim("Cotton")
        XCTAssertGreaterThan(cobalt.evidenceCount, 12)
        XCTAssertFalse(cobalt.evidence.contains { $0.source.id == shared.id })
        for (a, b) in [(cobalt.id, slate.id), (slate.id, cobalt.id)] {
            let result = try service.matchExamples(toward: a, away: b, field: .statement)
            let match = try XCTUnwrap(result.matches.first { $0.id == linen.id })
            XCTAssertFalse(match.separate)
            let filtered = result.ranked(.nearest, differentSources: true)
            XCTAssertFalse(filtered.contains { $0.id == linen.id })
            XCTAssertTrue(filtered.contains { $0.id == cotton.id })
        }
    }

    func testRejectsAbsentExpiredOrUnindexedExamples() throws {
        let (db, service, project, _) = try start()
        let keys = try ids(service)
        XCTAssertThrowsError(try service.matchExamples(toward: keys[0], away: keys[0]))
        XCTAssertThrowsError(try service.matchExamples(toward: keys[0], away: keys[6]))
        XCTAssertThrowsError(try service.matchExamples(toward: keys[0], away: keys[1], project: project))
        XCTAssertThrowsError(try service.matchExamples(toward: keys[0], away: "missing"))
        var policy = try MemoryPolicy.current(db)
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        XCTAssertThrowsError(try service.matchExamples(toward: keys[0], away: keys[1]))
    }

    func testRankingMatchesOriginalCosinesInBothFields() async throws {
        let (db, service, project, _) = try start()
        let keys = try ids(service)
        do { _ = try await service.embedLocally(batches: 20) }
        catch MemoryEmbeddingError.missingAssets { return }
        let embedder = MemoryEmbedder(settings: try MemoryPolicy.current(db).embedding)
        let tool = MemoryService(database: db, access: .tools)
        for field in MemoryTopicField.allCases {
            let result = try tool.matchExamples(toward: keys[0], away: keys[1], field: field)
            XCTAssertEqual(result.a.id, keys[0])
            XCTAssertEqual(result.b.id, keys[1])
            XCTAssertGreaterThan(result.matches.count, 2)
            XCTAssertTrue(result.matches.allSatisfy { $0.fact.project == project && $0.fact.active(at: Date()) })
            XCTAssertFalse(result.matches.contains { [keys[0], keys[1], keys[6], keys[7]].contains($0.id) })
            let phrases = try ([result.a, result.b] + result.matches.map(\.fact)).map { try XCTUnwrap(field.excerpt($0)) }
            let vectors = try await embedder.embed(phrases, use: .passage)
            func dot(_ i: Int, _ j: Int) -> Double {
                zip(vectors[i], vectors[j]).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
            }
            XCTAssertEqual(result.agreement, dot(0, 1), accuracy: 0.00001)
            for (i, match) in result.matches.enumerated() {
                XCTAssertEqual(match.toward, dot(0, i + 2), accuracy: 0.00001)
                XCTAssertEqual(match.away, dot(1, i + 2), accuracy: 0.00001)
                XCTAssertEqual(match.score(.distinct), match.toward - match.away, accuracy: 0.00001)
                XCTAssertEqual(match.score(.balanced), match.toward - match.away / 2, accuracy: 0.00001)
            }
            for mode in MemoryExamples.Emphasis.allCases {
                let ordered = result.ranked(mode, differentSources: true)
                XCTAssertGreaterThan(ordered.count, 2)
                XCTAssertTrue(ordered.allSatisfy(\.separate))
                let scores = ordered.map { $0.score(mode) }
                XCTAssertEqual(scores, scores.sorted(by: >))
            }
        }
        XCTAssertTrue(try service.receipts().isEmpty)
    }

    func testProjectAndSourceRevocationApplyToBothExampleSlots() async throws {
        let (db, service, project, hidden) = try start()
        let keys = try ids(service)
        do { _ = try await service.embedLocally(batches: 20) }
        catch MemoryEmbeddingError.missingAssets { return }
        let tool = MemoryService(database: db, access: .tools)
        let comparison = try tool.matchExamples(toward: keys[1], away: keys[0], project: project)
        XCTAssertFalse(comparison.matches.isEmpty)
        XCTAssertThrowsError(try tool.matchExamples(toward: keys[0], away: keys[7]))
        XCTAssertThrowsError(try tool.matchExamples(toward: keys[7], away: keys[0]))
        XCTAssertThrowsError(try tool.matchExamples(toward: keys[0], away: keys[1], project: hidden))
        XCTAssertThrowsError(try tool.matchExamples(toward: keys[0], away: keys[6]))
        let source = try XCTUnwrap(comparison.a.evidence.first?.source)
        let policy = try MemoryPolicy.current(db)
        try service.configure(policy.excluding(source))
        XCTAssertThrowsError(try tool.matchExamples(toward: keys[0], away: keys[1]))
        XCTAssertThrowsError(try tool.matchExamples(toward: keys[1], away: keys[0]))
    }
}
