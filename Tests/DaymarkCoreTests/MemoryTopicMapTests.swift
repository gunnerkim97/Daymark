import XCTest
@testable import DaymarkCore

final class MemoryTopicMapTests: XCTestCase {
    private func start(embedding: MemoryEmbeddingProvider) throws -> (MemoryService, Database, MemoryAtlasRequest) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("Topics.sqlite"))
        let service = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements, .projects, .tasks, .library]
        policy.embedding = .init(provider: embedding)
        try service.configure(policy)
        var request = MemoryAtlasRequest()
        request.lens = .topics
        return (service, database, request)
    }

    func testUnavailableVectorsCannotBecomePositions() throws {
        let (service, db, request) = try start(embedding: .off)
        try db.save(Note(title: "Library", body: "Open on Tuesday."))
        let snapshot = try request.read(from: service)
        let map = try XCTUnwrap(snapshot.map)
        XCTAssertGreaterThan(map.candidates, 0)
        XCTAssertNil(map.model)
        XCTAssertEqual(map.missing, snapshot.facts.count)
        XCTAssertTrue(map.points.isEmpty)
        XCTAssertNil(map.point(nil))
        XCTAssertTrue(map.neighbors(of: "absent").isEmpty)
        XCTAssertNil(map.cosine("a", "a"))
        XCTAssertTrue(request.canPage)
        try db.save(Note(title: "Unrelated", body: "Another topic."))
        let hidden = MemoryService(database: db, access: .tools)
        XCTAssertThrowsError(try hidden.topicMap(snapshot.facts, project: nil, field: .statement))
        XCTAssertThrowsError(try service.topicMap(snapshot.facts + snapshot.facts, project: nil, field: .statement))
    }

    func testProjectionRejectsPartialAndInvalidData() throws {
        let (service, db, request) = try start(embedding: .off)
        try db.save(Note(title: "Library", body: "Open on Tuesday."))
        let fact = try XCTUnwrap(request.read(from: service).facts.first)
        let bad = [
            RustMapResult(ids: [fact.id], cosines: [], points: [], retained: 0),
            RustMapResult(ids: ["other"], cosines: [], points: [[0, 0]], retained: 0),
            RustMapResult(ids: [fact.id], cosines: [], points: [[.nan, 1]], retained: 1),
            RustMapResult(ids: [fact.id], cosines: [1], points: [[1, 1]], retained: 1),
            RustMapResult(ids: [fact.id], cosines: [], points: [[1, 1]], retained: 1.1)
        ]
        for response in bad {
            XCTAssertThrowsError(try MemoryTopicMap(response, rows: [fact], field: .statement, model: nil))
        }
    }

    func testActualFieldsAndEveryPairAgainstIndependentCosine() async throws {
        let (service, db, request) = try start(embedding: .appleEnglish)
        for note in [
            Note(title: "Textile restoration", body: "Preserve woven cloth away from bright sunlight."),
            Note(title: "Natural dyes", body: "Protect indigo fibers from direct sun exposure."),
            Note(title: "Train arrivals", body: "A late express train delayed the school group at the station."),
            Note(title: "Open house", body: "The visitor center has printed a map of railway stops."),
            Note(title: "전시 안내", body: "이번 전시는 도서관에서 볼 수 있습니다.")
        ] { try db.save(note) }
        let pending = try request.read(from: service)
        XCTAssertTrue(pending.map?.points.isEmpty == true)
        do { _ = try await service.embedLocally(batches: 8) }
        catch MemoryEmbeddingError.missingAssets { return }
        let policy = try MemoryPolicy.current(db)
        let embedder = MemoryEmbedder(settings: policy.embedding)
        for field in MemoryTopicField.allCases {
            var chosen = request
            chosen.mapField = field
            let result = try chosen.read(from: service)
            let map = try XCTUnwrap(result.map)
            XCTAssertEqual(map.candidates, result.facts.count)
            XCTAssertGreaterThan(map.points.count, 2)
            XCTAssertGreaterThan(map.retained, 0)
            XCTAssertTrue(map.retained <= 1)
            XCTAssertTrue(map.missing >= 1)
            let texts = try map.points.map { try XCTUnwrap(field.excerpt($0.fact)) }
            let vectors = try await embedder.embed(texts, use: .passage)
            for (i, row) in map.points.enumerated() {
                let peers = map.neighbors(of: row.id)
                XCTAssertEqual(peers.count, map.points.count - 1)
                XCTAssertEqual(peers.map(\.cosine), peers.map(\.cosine).sorted(by: >))
                let sources = Set(row.fact.evidence.map(\.source))
                let independent = map.neighbors(of: row.id, differentSources: true)
                XCTAssertTrue(independent.allSatisfy { sources.isDisjoint(with: $0.point.fact.evidence.map(\.source)) })
                for (j, other) in map.points.enumerated() {
                    let cosine = try XCTUnwrap(map.cosine(row.id, other.id))
                    let dot = zip(vectors[i], vectors[j]).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
                    XCTAssertEqual(dot, cosine, accuracy: 0.00001)
                    XCTAssertEqual(map.cosine(other.id, row.id), cosine)
                }
            }
            let repeated = try XCTUnwrap(chosen.read(from: service).map)
            XCTAssertEqual(repeated.points.map(\.x), map.points.map(\.x))
            XCTAssertEqual(repeated.points.map(\.y), map.points.map(\.y))
        }
        let before = try request.read(from: service)
        let source = try XCTUnwrap(before.map?.points.first?.fact.evidence.first?.source)
        try service.configure(policy.excluding(source))
        XCTAssertThrowsError(try service.topicMap(before.facts, project: nil, field: .passage))
        let updated = try request.read(from: service)
        XCTAssertTrue(updated.facts.allSatisfy { !$0.evidence.map(\.source).contains(source) })
    }

    func testProjectScopeAndRevocationBeforeHandoff() async throws {
        let (service, db, base) = try start(embedding: .appleEnglish)
        let project = Project(name: "Morning")
        let privateProject = Project(name: "Evening")
        for item in [project, privateProject] { try db.save(item) }
        for task in ["Inspect the roof", "Inspect the windows", "Order more insulation"] {
            try service.add(.init(subject: "Repairs", predicate: "require", object: task, category: .semantic,
                                  projectID: project.id))
        }
        try service.add(.init(subject: "Insulation", predicate: "costs", object: "SECRET", category: .semantic,
                              projectID: privateProject.id))
        do { _ = try await service.embedLocally(batches: 8) }
        catch MemoryEmbeddingError.missingAssets { return }
        var query = base
        query.mapField = .statement
        query.category = .semantic
        query.search = "Repairs"
        let result = try query.read(from: service, project: project.id)
        let map = try XCTUnwrap(result.map)
        XCTAssertEqual(map.points.count, 3)
        XCTAssertTrue(map.points.allSatisfy { $0.fact.project == project.id })
        XCTAssertThrowsError(try service.topicMap(result.facts, project: privateProject.id, field: .statement))
        var policy = try MemoryPolicy.current(db)
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        let cleared = try query.read(from: service, project: project.id)
        XCTAssertTrue(cleared.map?.points.isEmpty == true)
        XCTAssertNil(cleared.map?.model)
    }
}
