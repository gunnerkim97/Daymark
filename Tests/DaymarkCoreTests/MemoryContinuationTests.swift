import XCTest
@testable import DaymarkCore

final class MemoryContinuationTests: XCTestCase {
    private func memory() throws -> MemoryService {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let service = MemoryService(database: try Database(url: directory.appendingPathComponent("Resume.sqlite")))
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

    private func rejected(_ operation: () async throws -> MemoryContinuation) async -> Bool {
        do { _ = try await operation(); return false } catch { return true }
    }

    func testReorderUnchangedRowsAndReassembleAcrossClients() async throws {
        let service = try memory()
        try add(service, "Gallery A", "Slate")
        try add(service, "Gallery B", "Bamboo")
        try add(service, "Gallery C", "Linen")
        let request = MemoryRequest("Gallery", budget: .extended, session: true)
        let old = try await service.retrieve(request)
        XCTAssertEqual(old.facts.count, 3)
        let second = MemoryService(database: try Database(url: service.database.url), access: .tools)
        let same = try await second.resume(old.receipt.id, with: request)
        XCTAssertEqual(same.context, "")
        XCTAssertEqual(same.metrics.incrementalTokens, 0)
        XCTAssertEqual(Set(same.order), Set([1,2,3]))
        XCTAssertTrue(same.dropped.isEmpty)
        XCTAssertEqual(try same.assemble(from: old.context), same.briefing.context)
        XCTAssertThrowsError(try same.assemble(from: ""))
        XCTAssertThrowsError(try same.assemble(from: old.context.replacingOccurrences(of: "Bamboo", with: "Paper")))
        XCTAssertEqual(try service.explain(same.briefing.receipt.id), same.briefing)
        XCTAssertEqual(try service.receipts().count, 2)
        let middle = try XCTUnwrap(try service.stats().medianMilliseconds)
        XCTAssertEqual(middle, (old.receipt.milliseconds + same.briefing.receipt.milliseconds) / 2, accuracy: 0.000001)
        try add(service, "Gallery D", "Recycled fiber", details: "한지 전시장에서 보존\n두 번째 줄")
        let added = try await second.resume(same.briefing.receipt.id, with: request)
        XCTAssertEqual(added.added, 1)
        XCTAssertEqual(added.metrics.reused, 3)
        XCTAssertEqual(try added.assemble(from: same.briefing.context), added.briefing.context)
        XCTAssertEqual(added.context.components(separatedBy: "\n").count, 2)
        XCTAssertTrue(added.context.contains("한지"))
        XCTAssertFalse(added.context.contains("Bamboo"))
        let transfers = try XCTUnwrap(service.stats().transfers)
        XCTAssertEqual(transfers.requests, 2)
        XCTAssertEqual(transfers.reusedLines, 6)
        XCTAssertEqual(transfers.incrementalTokens, added.metrics.incrementalTokens)
        XCTAssertEqual(transfers.reassembledTokens, same.briefing.receipt.estimatedTokens + added.briefing.receipt.estimatedTokens)
        let later = try await service.retrieve(request)
        XCTAssertEqual(added.briefing.context, later.context)
        XCTAssertEqual(added.sha256, MemoryKey.fingerprint(later.context))
    }

    func testContradictionsRevisionsAndRetirementCannotReuseOldText() async throws {
        let service = try memory()
        try add(service, "Guidebook", "Papyrus")
        let request = MemoryRequest("Guidebook", session: true)
        let initial = try await service.retrieve(request)
        try add(service, "Guidebook", "Vellum")
        let conflict = try await service.resume(initial.receipt.id, with: request)
        XCTAssertEqual(conflict.metrics.reused, 0)
        XCTAssertEqual(conflict.dropped, [1])
        XCTAssertEqual(conflict.added, 2)
        XCTAssertTrue(conflict.context.contains("\"conflict\":true"))
        let other = try XCTUnwrap(conflict.briefing.facts.first { $0.object.name == "Vellum" })
        try service.review(other, as: .reject)
        let cleared = try await service.resume(conflict.briefing.receipt.id, with: request)
        XCTAssertEqual(cleared.metrics.reused, 0)
        XCTAssertEqual(cleared.dropped, [1,2])
        XCTAssertFalse(cleared.context.contains("Vellum"))
        XCTAssertFalse(cleared.context.contains("\"conflict\":true"))
        let old = try XCTUnwrap(cleared.briefing.facts.first)
        try service.correct(old, object: "Bamboo", details: "New edition")
        let changed = try await service.resume(cleared.briefing.receipt.id, with: request)
        XCTAssertFalse(changed.context.contains("Papyrus"))
        XCTAssertTrue(changed.context.contains("Bamboo"))
        XCTAssertEqual(changed.dropped, [1])
        let latest = try XCTUnwrap(changed.briefing.facts.first)
        try service.review(latest, as: .forget)
        let empty = try await service.resume(changed.briefing.receipt.id, with: request)
        XCTAssertEqual(empty.context, "")
        XCTAssertTrue(empty.order.isEmpty)
        XCTAssertEqual(empty.dropped, [1])
        XCTAssertEqual(try empty.assemble(from: changed.briefing.context), "")
    }

    func testProjectAndSessionAreImmutableEvenWhenOmitted() async throws {
        let service = try memory()
        let a = Project(name: "Local"), b = Project(name: "Foreign")
        try service.database.save(a)
        try service.database.save(b)
        try add(service, "Guide", "Paper", project: a.id)
        try add(service, "Guide", "SECRET", project: b.id)
        let task = MemoryRequest("Guide", project: a.id, session: true)
        let old = try await service.retrieve(task)
        let follow = try await service.resume(old.receipt.id, with: .init("Guide", session: true))
        XCTAssertEqual(follow.briefing.receipt.project, a.id)
        XCTAssertFalse(follow.briefing.context.contains("SECRET"))
        XCTAssertEqual(try service.stats(project: a.id).transfers?.requests, 1)
        XCTAssertNil(try service.stats(project: b.id).transfers)
        let other = await rejected { try await service.resume(old.receipt.id, with: .init("Guide", project: b.id, session: true)) }
        let mismatch = await rejected { try await service.resume(old.receipt.id, with: .init("Guide", project: a.id)) }
        let ghost = await rejected { try await service.resume(UUID(), with: task) }
        XCTAssertTrue(other && mismatch && ghost)
        XCTAssertEqual(try service.receipts().count, 2)
        let client = MemoryService(database: service.database, access: .tools)
        var policy = try MemoryPolicy.current(service.database)
        policy.toolProjectID = b.id
        try service.configure(policy)
        let scoped = await rejected { try await client.resume(old.receipt.id, with: task) }
        XCTAssertTrue(scoped)
        policy = try MemoryPolicy.current(service.database)
        policy.allowTools = false
        try service.configure(policy)
        let stopped = await rejected { try await client.resume(old.receipt.id, with: task) }
        XCTAssertTrue(stopped)
    }

    func testBudgetAndReviewChangesCertifyExactRenderedBytes() async throws {
        let service = try memory()
        for index in 0..<12 {
            try add(service, "Leaflet \(index)", "Paper \(index)", details: String(repeating: "종이와 나무", count: 72))
        }
        let old = try await service.retrieve(.init("Leaflet", budget: .extended))
        let slim = try await service.resume(old.receipt.id, with: .init("Leaflet", budget: .compact))
        XCTAssertTrue(slim.order.count < old.facts.count)
        XCTAssertTrue(slim.metrics.incrementalTokens <= 500 && slim.briefing.receipt.estimatedTokens <= 500)
        XCTAssertEqual(try slim.assemble(from: old.context), slim.briefing.context)
        let fact = try XCTUnwrap(slim.briefing.facts.first)
        try service.review(fact, as: .confirm)
        var request = MemoryRequest("Leaflet", budget: .extended)
        request.recordReceipt = false
        let preview = try await service.resume(old.receipt.id, with: request)
        XCTAssertEqual(try service.receipts().count, 2)
        XCTAssertTrue(preview.context.contains("confirmed"))
        XCTAssertEqual(try preview.assemble(from: old.context), preview.briefing.context)
    }

    func testNewlySelectedClaimsAndDroppedLines() async throws {
        let service = try memory()
        try add(service, "Port", "Kelp")
        try add(service, "Repair", "Varnish")
        try add(service, "Repair", "PRIVATE_PROPOSAL", method: .worker)
        let first = try await service.retrieve(.init("Kelp", session: true))
        let next = try await service.resume(first.receipt.id, with: .init("Varnish", session: true))
        XCTAssertEqual(first.facts.count, 1)
        XCTAssertEqual(next.dropped, [1])
        XCTAssertEqual(next.order, [0])
        XCTAssertTrue(next.context.contains("Varnish"))
        XCTAssertFalse(next.context.contains("PRIVATE_PROPOSAL"))
        XCTAssertFalse(next.context.contains("Kelp"))
        XCTAssertEqual(try next.assemble(from: first.context), next.briefing.context)
    }
}
