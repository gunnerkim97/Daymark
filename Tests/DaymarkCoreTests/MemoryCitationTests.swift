import XCTest
@testable import DaymarkCore

final class MemoryCitationTests: XCTestCase {
    private func memory() throws -> MemoryService {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let service = MemoryService(database: try Database(url: directory.appendingPathComponent("Numbered.sqlite")))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements, .library, .projects, .tasks]
        policy.embedding = .init(provider: .off)
        policy.allowTools = true
        try service.configure(policy)
        return service
    }

    private func add(_ service: MemoryService, _ name: String, _ value: String, project: UUID? = nil,
                     details: String = "", method: MemoryOrigin = .person) throws {
        try service.add(MemoryEntry(subject: name, predicate: "uses storage", object: value, category: .decision,
                                    details: details, projectID: project, method: method))
    }

    private func compact(_ query: String) -> MemoryRequest {
        var result = MemoryRequest(query, budget: .extended, session: true)
        result.numberedCitations = true
        return result
    }

    func testNumberedAndClassicShowTheSameEvidenceAndRespectByteLimit() async throws {
        let s = try memory()
        for i in 0..<8 {
            try add(s, "Gallery \(i)", "초판 \(i)", details: "판화 \(i) \u{2028} Edition \(i)")
        }
        let result = try await s.retrieve(compact("Gallery"))
        let full = try await s.retrieve(.init("Gallery", budget: .extended, session: true))
        XCTAssertTrue(result.facts.count >= 4)
        XCTAssertEqual(result.facts, full.facts)
        XCTAssertTrue(result.context.utf8.count < full.context.utf8.count)
        XCTAssertEqual(try s.explain(result.receipt.id), result)
        let lines = result.context.components(separatedBy: "\n")
        for (i, fact) in result.facts.enumerated() {
            let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(lines[i+1].utf8)) as? [String: Any])
            XCTAssertEqual(obj["id"] as? String, String(i+1))
            XCTAssertEqual(obj["claim"] as? String, fact.statement)
            XCTAssertEqual(obj["trust"] as? String, fact.trust.rawValue)
            XCTAssertEqual(obj["source"] as? String, fact.evidence.first?.source.kind)
            XCTAssertNil(obj["location"])
            let ref = try s.citation(receipt: result.receipt.id, position: i+1)
            XCTAssertEqual(ref.fact, fact)
            XCTAssertEqual(ref.evidence, try s.evidence(fact.id, revision: fact.revision))
            XCTAssertEqual(try s.citation(receipt: full.receipt.id, position: i+1).fact.id, fact.id)
        }
        for n in [1, 140, 280, 333, 420, 500, 720, 1024, 2000, 24_000] {
            var request = compact("Gallery")
            request.contextByteLimit = n
            let limited = try await s.retrieve(request)
            XCTAssertLessThanOrEqual(limited.context.utf8.count, n)
            XCTAssertEqual(try s.explain(limited.receipt.id), limited)
            if n < 150 { XCTAssertTrue(limited.context.isEmpty) }
            if n == 24_000 { XCTAssertEqual(limited.context, result.context) }
        }
    }

    func testDeletingTheNewestEntryKeepsEarlierPositionsAndUnrelatedSessions() async throws {
        let service = try memory()
        let old = try MemoryEntry(subject: "Gallery", predicate: "requires", object: "Blue paper", category: .decision)
        let new = try MemoryEntry(subject: "Gallery", predicate: "needs", object: "Fresh ink", category: .prospective)
        try service.add(old)
        let earlier = try await service.retrieve(compact("Gallery"))
        try service.add(new)
        let both = try await service.retrieve(compact("Gallery"))
        XCTAssertEqual(both.facts.count, 2)
        let keep = try XCTUnwrap(both.facts.firstIndex { $0.evidence.first?.source.id == old.id })
        let remove = 1 - keep
        let writer = try Database(url: service.database.url)
        try writer.delete(MemoryEntry.self, id: new.id)
        let report = try service.synchronize()
        XCTAssertFalse(report.rebuilt)
        XCTAssertEqual(report.changedSources, 1)
        XCTAssertEqual(try service.explain(earlier.receipt.id), earlier)
        XCTAssertEqual(try service.citation(receipt: both.receipt.id, position: keep + 1).fact, both.facts[keep])
        XCTAssertThrowsError(try service.citation(receipt: both.receipt.id, position: remove + 1))
        XCTAssertFalse(try service.explain(both.receipt.id).context.contains("Fresh ink"))
        try writer.delete(MemoryEntry.self, id: old.id)
        XCTAssertTrue(try service.explain(both.receipt.id).facts.isEmpty)
    }

    func testRewoundAllocatorCannotPassForAnOrdinaryDelete() async throws {
        let service = try memory()
        try add(service, "Old", "Original")
        let last = try MemoryEntry(subject: "New", predicate: "needs", object: "Blue paper", category: .decision)
        try service.add(last)
        let history = try await service.retrieve(compact("New"))
        let db = service.database
        try db.delete(MemoryEntry.self, id: last.id)
        // Simulate an earlier database state restored in place, retaining
        // this file's identity but rolling back its allocation counter.
        try db.memoryQuery("UPDATE sqlite_sequence SET seq=(SELECT max(seq) FROM records) WHERE name='records'")
        XCTAssertTrue(try service.synchronize().rebuilt)
        XCTAssertThrowsError(try service.explain(history.receipt.id))
    }

    func testNumbersRemainBoundToTheOriginalPositionsAcrossCorrectionAndDeletion() async throws {
        let s = try memory()
        for i in 1...3 { try add(s, "Gallery \(i)", "Stock \(i)") }
        let initial = try await s.retrieve(compact("Gallery"))
        let receipt = initial.receipt.id
        guard initial.facts.count == 3 else { throw DaymarkError("Expected three claims.") }
        try s.correct(initial.facts[0], object: "Different material", details: "Updated requirement")
        XCTAssertThrowsError(try s.citation(receipt: receipt, position: 1))
        let id = try XCTUnwrap(initial.facts[1].evidence.first?.source.id)
        try s.database.delete(MemoryEntry.self, id: id)
        XCTAssertThrowsError(try s.citation(receipt: receipt, position: 2))
        let third = try s.citation(receipt: receipt, position: 3)
        XCTAssertEqual(third.fact, initial.facts[2])
        let replay = try s.explain(receipt)
        XCTAssertEqual(replay.facts, [initial.facts[2]])
        XCTAssertTrue(replay.context.contains("\"id\":\"3\""))
        XCTAssertFalse(replay.context.contains("\"id\":\"1\""))
        for n in [0,4,61] { XCTAssertThrowsError(try s.citation(receipt: receipt, position: n)) }
    }

    func testConflictAndScopeChecksAlsoApplyToReceiptNumbers() async throws {
        let s = try memory()
        let p = Project(name: "Workshop")
        try s.database.save(p)
        try add(s, "Gallery", "Hemp", project: p.id)
        var request = compact("Gallery")
        request.project = p.id
        let initial = try await s.retrieve(request)
        let item = try XCTUnwrap(initial.facts.firstIndex { $0.subject.name == "Gallery" })
        let remote = MemoryService(database: s.database, access: .tools)
        let original = try remote.citation(receipt: initial.receipt.id, position: item+1)
        XCTAssertFalse(original.conflicting)
        XCTAssertThrowsError(try remote.citation(receipt: initial.receipt.id, position: item+1, project: UUID()))
        try add(s, "Gallery", "Cotton", project: p.id)
        XCTAssertThrowsError(try remote.citation(receipt: initial.receipt.id, position: item+1))
        let next = try await remote.resume(initial.receipt.id, with: request)
        let fresh = next.briefing
        XCTAssertEqual(try next.assemble(from: initial.context), fresh.context)
        let index = try XCTUnwrap(fresh.facts.firstIndex { $0.id == original.fact.id })
        XCTAssertTrue(try remote.citation(receipt: fresh.receipt.id, position: index+1).conflicting)
        XCTAssertTrue(fresh.context.contains("\"conflict\":true"))
        var settings = try MemoryPolicy.current(s.database)
        settings.allowTools = false
        try s.configure(settings)
        XCTAssertThrowsError(try remote.citation(receipt: fresh.receipt.id, position: index+1))
    }

    func testChangingFormatAndOrderingCannotReuseAnIncorrectLine() async throws {
        let s = try memory()
        for (name, type) in [("A", "Slate"), ("B", "Bamboo"), ("C", "Linen")] {
            try add(s, "Gallery " + name, type)
        }
        let first = try await s.retrieve(compact("Gallery"))
        let last = try XCTUnwrap(first.facts.last)
        let request = compact(last.subject.name)
        let next = try await s.resume(first.receipt.id, with: request)
        XCTAssertEqual(try next.assemble(from: first.context), next.briefing.context)
        for (i, slot) in next.order.enumerated() {
            if slot > 0 { XCTAssertEqual(next.briefing.facts[i].id, first.facts[slot-1].id) }
        }
        XCTAssertTrue(next.order.contains(3))
        XCTAssertEqual(next.order.first, 3)
        XCTAssertEqual(next.metrics.incrementalTokens, 0)
        let literal = #"{"claim":"a,\"id\":\"12\",b","id":"12","kind":"semantic"}"#
        let expected = #"{"claim":"a,\"id\":\"12\",b","id":"3","kind":"semantic"}"#
        XCTAssertEqual(MemoryContinuation.renumber(literal, from: 12, to: 3), expected)
        XCTAssertNil(MemoryContinuation.renumber(literal, from: 1, to: 3))
        XCTAssertNil(MemoryContinuation.renumber(literal + literal, from: 12, to: 3))
        var standard = request
        standard.numberedCitations = false
        let long = try await s.resume(next.briefing.receipt.id, with: standard)
        XCTAssertTrue(long.order.allSatisfy { $0 == 0 })
        XCTAssertEqual(try long.assemble(from: next.briefing.context), long.briefing.context)
    }
}
