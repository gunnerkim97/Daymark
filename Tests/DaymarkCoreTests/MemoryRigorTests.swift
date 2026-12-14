import XCTest
@testable import DaymarkCore

final class MemoryRigorTests: XCTestCase {
    private struct Fixture {
        let service: MemoryService
        let project: Project
        let task: WorkItem

        @discardableResult
        func add(_ text: String, title: String = "Packing") throws -> UUID {
            var note = Note(title: title, body: text)
            note.taskID = task.id
            try service.database.save(note)
            return note.id
        }
    }

    private func fixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let database = try Database(url: directory.appendingPathComponent("Archive.sqlite"))
        let project = Project(name: "Gallery")
        var task = WorkItem(title: "Label frames")
        task.projectID = project.id
        task.deadline = Date(timeIntervalSince1970: 1_908_000_000)
        try database.save(project)
        try database.save(task)
        let service = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .tasks, .library]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        return Fixture(service: service, project: project, task: task)
    }

    func testCodeLookupKeepsPunctuationAndDoesNotGuessAnAdjacentLabel() async throws {
        let f = try fixture()
        let first = try f.add("In the oak cabinet look for tag (FR-91).")
        let second = try f.add("FR-91은 두 번째 고리에도 있습니다.")
        for code in ["FR-91A", "XFR-91", "FR-910", "FR-91-B", "FR-91_0", "FR_91"] {
            try f.add("A similar tag \(code) belongs in the drawer.")
        }
        let answer = try await f.service.retrieve(.init("ｆｒ－９１"))
        XCTAssertEqual(Set(answer.facts.compactMap { $0.evidence.first?.source.id }), [first, second])
        XCTAssertEqual(answer.facts.count, 2)
        XCTAssertEqual(try f.service.explain(answer.receipt.id).context, answer.context)
        let other = try await f.service.retrieve(.init("FR_91"))
        XCTAssertEqual(other.facts.count, 1)
        XCTAssertTrue(other.context.contains("FR_91"))
        let missing = try await f.service.retrieve(.init("FR-92", project: f.project.id, session: true))
        XCTAssertTrue(missing.facts.isEmpty)
        XCTAssertEqual(missing.context, "")
    }

    func testLinkedClaimsSurviveWithoutTurningACommonTaskIntoEvidence() async throws {
        let f = try fixture()
        let a = try f.add("Quartz Collective depends on Cedar House.")
        let b = try f.add("Cedar House uses Mulberry.")
        let c = try f.add("Mulberry is owned by Lake Press.")
        try f.add("A parcel of marigolds arrived on Saturday.")
        let second = Project(name: "Other")
        var task = WorkItem(title: "File paperwork")
        task.projectID = second.id
        var other = Note(title: "Invoice", body: "Cedar House uses Clay.")
        other.taskID = task.id
        try f.service.database.save(second)
        try f.service.database.save(task)
        try f.service.database.save(other)

        let direct = try await f.service.retrieve(.init("Quartz Collective", hops: 0))
        XCTAssertEqual(direct.facts.compactMap { $0.evidence.first?.source.id }, [a])
        let expanded = try await f.service.retrieve(.init("Quartz Collective", budget: .compact, hops: 3))
        XCTAssertEqual(Set(expanded.facts.compactMap { $0.evidence.first?.source.id }), [a, b, c])
        XCTAssertEqual(expanded.facts.count, 3)
        XCTAssertLessThanOrEqual(expanded.receipt.estimatedTokens, 500)
        let inventory = try await f.service.retrieve(.init("", task: f.task.id))
        XCTAssertTrue(inventory.facts.contains { $0.predicate.rawValue == "concerns" })
        XCTAssertFalse(inventory.receipt.selections.contains { $0.reasons.contains("Named entity") })
        let work = try await f.service.retrieve(.init(f.task.title))
        XCTAssertTrue(work.facts.contains { $0.predicate.rawValue == "has_deadline" })
    }

    func testPredicateCanDisambiguateClaimsAfterAliasMerge() async throws {
        let f = try fixture()
        try f.add("Glass Group requires daylight.")
        try f.add("Glass Team prefers oak.")
        try f.add("Glass Society requires marble.")
        let from = try XCTUnwrap(f.service.entities(named: "Glass Group").first { $0.kind == .concept })
        let to = try XCTUnwrap(f.service.entities(named: "Glass Team").first { $0.kind == .concept })
        try f.service.merge(from, into: to, project: f.project.id)
        let answer = try await f.service.retrieve(.init("What does Glass Team require?", limit: 1))
        XCTAssertEqual(answer.facts.first?.object.name, "daylight")
        XCTAssertEqual(answer.facts.first?.subject.id, to.id)
    }

    func testNamedSessionKeepsConnectedEvidenceAheadOfGeneralProjectHistory() async throws {
        let f = try fixture()
        let a = try f.add("Quartz Collective depends on Cedar House.")
        let b = try f.add("Cedar House uses Mulberry.")
        let c = try f.add("Mulberry is owned by Lake Press.")
        for color in ["terracotta", "amber", "linen"] {
            try f.add("Staff prefers \(color).")
        }
        let question = MemoryRequest("Who supplies Quartz Collective?", project: f.project.id,
                                     task: f.task.id, limit: 3, session: true)
        let answer = try await f.service.retrieve(question)
        XCTAssertEqual(Set(answer.facts.compactMap { $0.evidence.first?.source.id }), [a, b, c])
        let general = try await f.service.retrieve(.init("Resume", project: f.project.id, session: true))
        XCTAssertTrue(general.facts.contains { $0.subject.name == "Staff" })
    }

    func testUncorroboratedVectorTiesNeedDistinctSourcesAndNoClearCluster() throws {
        let f = try fixture()
        for i in 1...18 { try f.add("Hall \(i) opens in the morning.") }
        let facts = try f.service.timeline().filter { $0.predicate.rawValue == "records" }
        XCTAssertEqual(facts.count, 18)
        let request = MemoryRequest("Imaginary location")
        func vector(_ fact: MemoryFact, _ cosine: Double, lexical: Double = 0) -> MemoryNeighbor {
            let hit = MemoryHit(id: fact.id, score: 1, lexical: lexical, semantic: cosine, graph: 0, hops: 0)
            return MemoryNeighbor(fact: fact, match: hit)
        }
        func selection(_ values: [MemoryNeighbor]) -> [MemoryNeighbor] {
            let ranking = MemoryRelevance(phrase: "imaginary location", neighbors: values)
            return ranking.select(values, for: request, exact: []).hits
        }
        let tied = facts.map { vector($0, 0.46) }
        XCTAssertTrue(selection(tied).isEmpty)
        XCTAssertEqual(selection([vector(facts[0], 0.66)] + tied.dropFirst()).map(\.id), [facts[0].id])
        XCTAssertFalse(selection([vector(facts[0], 0.46, lexical: 1)] + tied.dropFirst()).isEmpty)
        let cluster = Array(tied.prefix(8)) + facts.dropFirst(8).map { vector($0, 0.24) }
        XCTAssertEqual(selection(cluster).count, 8)
        let repeated = Array(repeating: tied[0], count: 10)
        XCTAssertFalse(selection(repeated).isEmpty)
    }

    func testExpandedCodePoolStillChecksProjectReviewAndSourceVisibility() async throws {
        let f = try fixture()
        let db = f.service.database
        let wanted = try f.add("In this inventory the reference SN-63 belongs to the polar exhibition at the main gallery.")
        var other = WorkItem(title: "Unrelated")
        let separate = Project(name: "Annex")
        other.projectID = separate.id
        func hidden(_ title: String) -> Note {
            var item = Note(title: title, body: "SN-63 HIDDEN")
            item.taskID = f.task.id
            return item
        }
        var tagged = hidden("Private")
        tagged.tags = ["비공개"]
        var external = hidden("Separate")
        external.taskID = other.id
        let excluded = hidden("Excluded")
        let rejected = hidden("Rejected")
        try db.transaction {
            try db.save(separate)
            try db.save(other)
            for note in [tagged, external, excluded, rejected] { try db.save(note) }
            for i in 0..<120 { try f.add("SN-63-\(i) inventory") }
        }
        var policy = try XCTUnwrap(db.get(MemoryPolicy.self, id: MemoryPolicy.singleton))
        policy.allowTools = true
        policy.toolProjectID = f.project.id
        policy.exclusions.insert(.init(excluded))
        try f.service.configure(policy)
        let source = try f.service.sourceDetail(.init(rejected), project: f.project.id)
        for fact in source.facts { try f.service.review(fact, as: .reject) }
        let reader = MemoryService(database: try Database(url: db.url), access: .tools)
        for session in [false, true] {
            let response = try await reader.retrieve(.init("SN-63", budget: .compact, limit: 2, session: session))
            XCTAssertEqual(response.facts.compactMap { $0.evidence.first?.source.id }, [wanted])
            XCTAssertEqual(response.receipt.project, f.project.id)
            XCTAssertTrue(response.context.contains("polar exhibition"))
            XCTAssertFalse(response.context.contains("HIDDEN"))
            XCTAssertEqual(try reader.explain(response.receipt.id).context, response.context)
        }
        try db.delete(Note.self, id: wanted)
        let deleted = try await reader.retrieve(.init("SN-63"))
        XCTAssertTrue(deleted.context.isEmpty)
    }
}
