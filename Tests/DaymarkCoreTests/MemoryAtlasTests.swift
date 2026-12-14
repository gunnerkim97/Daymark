import XCTest
@testable import DaymarkCore

final class MemoryAtlasTests: XCTestCase {
    private func setup(apple: Bool = false) throws -> (MemoryService, Database) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let db = try Database(url: directory.appendingPathComponent("Map.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.embedding = .init(provider: apple ? .appleEnglish : .off)
        policy.providers = [.statements, .projects, .tasks, .library]
        try service.configure(policy)
        return (service, db)
    }

    private func fact(_ id: Int, _ a: String, _ b: String, value: Bool = false, updated: Date = .distantPast) -> MemoryFact {
        MemoryFact(id: String(id), subject: .init(.concept, a), predicate: .init(rawValue: "uses"),
                   object: .init(value ? .value : .concept, b), project: nil, category: .semantic, trust: .statement,
                   confidence: 1, method: .person, evidence: [], evidenceCount: 0, validFrom: nil, validUntil: nil,
                   supersededBy: nil, negated: false, updated: updated, revision: "original")
    }

    func testConnectedGroupsWithoutFalseStatusBridges() throws {
        let facts = [fact(1, "A", "B"), fact(2, "A", "C"), fact(3, "B", "C"),
                     fact(4, "D", "E"), fact(5, "E", "F"), fact(6, "D", "F"),
                     fact(7, "A", "Open", value: true), fact(8, "D", "Open", value: true)]
        let groups = MemoryAtlasGroup.partition(facts)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.flatMap(\.facts).map(\.id).sorted(), facts.map(\.id).sorted())
        XCTAssertTrue(groups.allSatisfy { $0.entityCount == 4 })
        let bridge = fact(9, "B", "F")
        let linked = MemoryAtlasGroup.partition(facts + [bridge])
        XCTAssertEqual(linked.count, 2)
        XCTAssertEqual(linked.flatMap(\.facts).filter { $0.id == "9" }.count, 1)
        XCTAssertEqual(linked, MemoryAtlasGroup.partition((facts + [bridge]).reversed()))
        for group in linked {
            let scene = group.scene(capacity: 9)
            XCTAssertEqual(scene.entities.count, group.entityCount)
            XCTAssertEqual(scene.positions(), group.scene(capacity: 9).positions())
        }
    }

    func testRootedScenePreservesDirectionAndSelection() throws {
        let facts = (0..<33).map { fact($0, "Cell \($0)", "Cell \($0+1)") } +
            [fact(33, "Cell 1", "Cell 0"), fact(34, "Cell 0", "Cell 0")]
        let group = try XCTUnwrap(MemoryAtlasGroup.partition(facts, isolate: facts[0].subject.id).first)
        let scene = group.scene(anchor: "0", capacity: 5)
        XCTAssertEqual(scene.entities.count, 5)
        XCTAssertEqual(scene.root.id, facts[0].subject.id)
        XCTAssertFalse(scene.facts.contains { $0.id == "30" })
        let emphasized = scene.strokes(highlighting: "33")
        XCTAssertEqual(emphasized.first?.subject.name, "Cell 1")
        XCTAssertEqual(emphasized.first?.object.name, "Cell 0")
        XCTAssertTrue(emphasized.contains { $0.id == "34" })
        XCTAssertFalse(emphasized.contains { $0.id == "0" })
        let later = group.scene(anchor: "30", capacity: 3)
        XCTAssertEqual(later.entities.count, 3)
        XCTAssertTrue(later.facts.contains { $0.id == "30" })
        XCTAssertEqual(Set(later.entities.map(\.id)).count, 3)
        let loop = try XCTUnwrap(MemoryAtlasGroup.partition([facts[34]]).first).scene()
        XCTAssertEqual(loop.positions().count, 1)
        XCTAssertEqual(loop.next(at: loop.root.id, after: "34")?.id, "34")
    }

    func testGeometryLimitsForChainsStarsAndPairs() throws {
        for count in 2...9 {
            let chain = (1..<count).map { fact($0, "Cell \($0)", "Cell \($0+1)") }
            let star = (1..<count).map { fact($0, "Cell 1", "Cell \($0+1)") }
            for input in [chain, star] {
                let group = try XCTUnwrap(MemoryAtlasGroup.partition(input, isolate: input[0].subject.id).first)
                let points = group.scene(capacity: count).positions()
                XCTAssertEqual(points.count, count)
                XCTAssertTrue(points.allSatisfy { abs($0.x) <= 1 && abs($0.y) <= 1 })
                for (i, a) in points.enumerated() {
                    for b in points.dropFirst(i + 1) {
                        XCTAssertGreaterThan(hypot(a.x - b.x, a.y - b.y), 0.45)
                    }
                }
            }
        }
        XCTAssertGreaterThan(MemoryAtlasPoint.radius(cosine: 0.7), MemoryAtlasPoint.radius(cosine: 0.9))
        XCTAssertEqual(MemoryAtlasPoint.radius(cosine: 1), 0.55, accuracy: 0.0001)
    }

    func testFiltersPagesPermissionsAndIsolatedHops() throws {
        let (service, db) = try setup()
        let project = Project(name: "Spring"), other = Project(name: "Winter")
        try db.save(project)
        try db.save(other)
        try service.add(.init(subject: "Studio", predicate: "uses", object: "Cedar", category: .semantic, projectID: project.id))
        try service.add(.init(subject: "Cedar", predicate: "needs", object: "물", category: .semantic,
                              projectID: project.id, method: .worker))
        try service.add(.init(subject: "Cedar", predicate: "needs", object: "Secret", category: .semantic, projectID: other.id))
        var query = MemoryAtlasRequest()
        query.category = .semantic
        query.search = "studio"
        let direct = try query.read(from: service, project: project.id)
        XCTAssertEqual(direct.facts.count, 1)
        let id = try XCTUnwrap(direct.facts.first?.subject.id)
        query.search = ""
        query.isolate = id
        XCTAssertEqual(try query.read(from: service, project: project.id).facts.count, 1)
        query.depth = 2
        XCTAssertEqual(try query.read(from: service, project: project.id).facts.count, 2)
        query.review = .unverified
        let proposals = try query.read(from: service, project: project.id)
        XCTAssertEqual(proposals.facts.map(\.object.name), ["물"])
        query = query.clearingFilters()
        query.lens = .similarity
        query.origin = direct.facts.first?.id
        XCTAssertTrue(try query.read(from: service, project: project.id).matches.isEmpty)
        XCTAssertThrowsError(try query.read(from: service, project: other.id))
        var policy = try MemoryPolicy.current(db)
        policy.enabled = false
        try service.configure(policy)
        XCTAssertThrowsError(try query.read(from: service))
    }

    func testRealSemanticNeighborsFollowModelAndSourceRevocation() async throws {
        let (service, db) = try setup(apple: true)
        let a = Note(title: "Restoration plan", body: "Preserve the oldest textile samples to document how natural dyes fade.")
        let b = Note(title: "Textile dyes", body: "Avoid direct sunlight when storing delicate woven material.")
        try db.save(a)
        try db.save(b)
        do { _ = try await service.embedLocally(batches: 4) }
        catch MemoryEmbeddingError.missingAssets { return }
        var query = MemoryAtlasRequest()
        query.lens = .similarity
        let result = try query.read(from: service)
        let origin = try XCTUnwrap(result.center)
        let expected = try service.similar(to: origin.id, limit: 60)
        XCTAssertEqual(result.matches.map(\.id), expected.filter { $0.match.semantic > 0 }.map(\.id))
        XCTAssertGreaterThan(result.matches.count, 0)
        let positions = MemoryAtlasPoint.similarity(result.matches)
        for (point, hit) in zip(positions.dropFirst(), result.matches) {
            XCTAssertEqual(hypot(point.x, point.y), MemoryAtlasPoint.radius(cosine: hit.match.semantic), accuracy: 1e-10)
        }
        query.origin = origin.id
        query.otherEntities = true
        let unrelated = try query.read(from: service)
        let keys = [origin.subject.id, origin.object.id]
        let expectedIDs = result.matches.filter { !keys.contains($0.fact.subject.id) && !keys.contains($0.fact.object.id) }
        XCTAssertEqual(unrelated.matches.map(\.id), expectedIDs.map(\.id))
        query.otherEntities = false
        query.otherSources = true
        let separate = try query.read(from: service)
        let sources = Set(origin.evidence.map(\.source))
        XCTAssertTrue(separate.facts.allSatisfy { sources.isDisjoint(with: $0.evidence.map(\.source)) })
        let removed = try XCTUnwrap(origin.evidence.first?.source)
        query.origin = origin.id
        try service.configure(MemoryPolicy.current(db).excluding(removed))
        XCTAssertThrowsError(try query.read(from: service))
    }

    func testHistoryKeepsValidityEventsAndUndatedEvidenceSeparate() throws {
        let (service, _) = try setup()
        let then = Date(timeIntervalSince1970: 1_700_000_000)
        let end = then.addingTimeInterval(6 * 86_400)
        try service.add(.init(subject: "Press", predicate: "uses", object: "Ink", category: .decision,
                              starts: then, ends: end, now: then))
        var query = MemoryAtlasRequest()
        XCTAssertTrue(try query.read(from: service).facts.isEmpty)
        query.lens = .history
        let history = try query.read(from: service)
        XCTAssertEqual(history.days.map { $0.events.map(\.kind) }, [[.ended], [.began]])
        XCTAssertEqual(history.days.first?.events.first?.date, end)
        let undated = MemoryAtlasDay.ledger(history.facts + [fact(20, "Playbook", "Always ask")])
        XCTAssertEqual(undated.last?.events.first?.kind, .undated)
        XCTAssertNil(undated.last?.date)
    }

    func testOlderMatchKeepsScopeSkipsEmptySetsAndStopsAtBound() throws {
        let (memory, db) = try setup()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let project = Project(name: "Guide")
        let other = Project(name: "Private draft")
        let width = MemoryAtlasRequest.pageSize
        try db.transaction {
            try db.save(project)
            try db.save(other)
            for i in 0...(2 * width) {
                let label = i == 0 ? "Final 입구 표지판" : "Stop " + String(i)
                try db.save(MemoryEntry(subject: "Record", predicate: "includes", object: label,
                                        category: .decision, projectID: project.id, now: base.addingTimeInterval(Double(i))))
            }
            try db.save(MemoryEntry(subject: "Record", predicate: "includes", object: "Draft 입구 표지판",
                                    category: .decision, projectID: other.id, now: base.addingTimeInterval(550)))
        }
        var query = MemoryAtlasRequest()
        query.search = "표지판"
        query.category = .decision
        let recent = try query.read(from: memory, project: project.id)
        XCTAssertTrue(recent.more && recent.facts.isEmpty)
        let one = try query.olderMatch(from: memory, project: project.id, pages: 1)
        XCTAssertEqual(one.offset, width)
        let found = try query.olderMatch(from: memory, project: project.id)
        XCTAssertEqual(found.offset, 2 * width)
        XCTAssertEqual(found.category, query.category)
        XCTAssertEqual(found.search, query.search)
        let matches = try found.read(from: memory, project: project.id)
        XCTAssertEqual(matches.facts.map(\.object.name), ["Final 입구 표지판"])
        XCTAssertThrowsError(try query.olderMatch(from: memory, project: nil, pages: 25))
        query.lens = .similarity
        XCTAssertThrowsError(try query.olderMatch(from: memory, project: nil))
    }

    func testEmptyAndPagedWindowsStayWithinEntityAndCategory() throws {
        let (service, db) = try setup()
        var query = MemoryAtlasRequest()
        XCTAssertTrue(try query.read(from: service).groups.isEmpty)
        let limit = MemoryAtlasRequest.pageSize
        let date = Date(timeIntervalSince1970: 1_665_123_456)
        try db.transaction {
            for i in 0..<(limit + 7) {
                try db.save(MemoryEntry(subject: "Atlas journal", predicate: "includes", object: "Map \(i)",
                                        category: .episodic, now: date.addingTimeInterval(Double(i))))
            }
            try db.save(MemoryEntry(subject: "Another series", predicate: "includes", object: "Cover",
                                    category: .decision, now: date))
        }
        query.category = .episodic
        let recent = try query.read(from: service)
        XCTAssertEqual(recent.inspected, limit)
        XCTAssertEqual(recent.groups.count, 1)
        XCTAssertEqual(recent.groups.first?.scene().entities.count, 7)
        XCTAssertTrue(recent.more)
        query.offset = limit
        let earlier = try query.read(from: service)
        XCTAssertFalse(earlier.more)
        XCTAssertEqual(earlier.facts.count, 7)
        XCTAssertTrue(Set(earlier.facts.map(\.id)).isDisjoint(with: recent.facts.map(\.id)))
        query.category = nil
        query.lens = .history
        query.isolate = try XCTUnwrap(earlier.facts.first?.subject.id)
        XCTAssertEqual(try query.read(from: service).facts.count, 7)
        query.search = "Map 4"
        XCTAssertEqual(try query.read(from: service).facts.map(\.object.name), ["Map 4"])
        query = query.clearingFilters()
        XCTAssertEqual(query.offset, 0)
        XCTAssertNotNil(query.isolate)
        XCTAssertFalse(query.filtered)
    }

    func testTimelineFollowsCorrectionAndExcludesRemovedCitations() throws {
        let (service, db) = try setup()
        let entry = try MemoryEntry(subject: "Poster", predicate: "uses", object: "Blue", category: .decision,
                                    now: Date(timeIntervalSince1970: 1_690_001_000))
        try service.add(entry)
        var query = MemoryAtlasRequest()
        let original = try XCTUnwrap(query.read(from: service).facts.first)
        _ = try service.correct(original, object: "Gold", details: "The final proof specifies gold.")
        let current = try query.read(from: service)
        XCTAssertEqual(current.facts.map(\.object.name), ["Gold"])
        query.lens = .history
        query.isolate = original.subject.id
        let history = try query.read(from: service)
        let previous = try XCTUnwrap(history.days.flatMap(\.events).first { $0.kind == .replaced })
        XCTAssertEqual(previous.fact.id, original.id)
        XCTAssertEqual(previous.fact.supersededBy, current.facts.first?.id)
        let permission = try MemoryPolicy.current(db).excluding(.init(entry))
        try service.configure(permission)
        let filtered = try query.read(from: service)
        XCTAssertTrue(filtered.days.flatMap(\.events).allSatisfy { $0.fact.id != original.id })
    }

    func testLedgerRespectsLocalCivilDatesAcrossTimeZones() throws {
        let instant = Date(timeIntervalSince1970: 1_704_067_200)
        let observations = [fact(1, "Plan", "A", updated: instant),
                            fact(2, "Plan", "B", updated: instant.addingTimeInterval(10 * 3600))]
        var seoul = Calendar(identifier: .gregorian)
        seoul.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        XCTAssertEqual(MemoryAtlasDay.ledger(observations, calendar: seoul).map { $0.events.count }, [2])
        let days = MemoryAtlasDay.ledger(observations, calendar: pacific)
        XCTAssertEqual(days.map { $0.events.count }, [1, 1])
        XCTAssertEqual(days.last?.date, pacific.startOfDay(for: instant))
    }

    func testDenseNeighborhoodsKeepAssertionsReachable() throws {
        let facts = (0..<160).map { i in fact(i, "Node \(i % 10)", "Peer \(i / 10)") }
        let direct = MemoryAtlasGroup.partition(facts)
        XCTAssertEqual(direct, MemoryAtlasGroup.partition(facts.reversed()))
        XCTAssertEqual(direct.flatMap(\.facts).count, facts.count)
        let group = try XCTUnwrap(MemoryAtlasGroup.partition(facts, isolate: facts[0].subject.id).first)
        for item in facts {
            let scene = group.scene(anchor: item.id, capacity: 100)
            let visible = scene.strokes(highlighting: item.id)
            XCTAssertEqual(scene.entities.count, 9)
            XCTAssertLessThanOrEqual(visible.count, 10)
            XCTAssertEqual(visible.first?.id, item.id)
            XCTAssertEqual(Set(visible.flatMap { [$0.subject.id, $0.object.id] }), Set(scene.entities.map(\.id)))
        }
    }
}
