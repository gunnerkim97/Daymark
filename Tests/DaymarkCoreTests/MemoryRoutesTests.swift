import XCTest
@testable import DaymarkCore

final class MemoryRoutesTests: XCTestCase {
    private func library() throws -> MemoryService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Routes.sqlite"))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements, .library, .projects]
        policy.embedding = .init(provider: .off)
        let service = MemoryService(database: db)
        try service.configure(policy)
        return service
    }

    private func endpoints(_ service: MemoryService) throws -> (String, String) {
        (try XCTUnwrap(service.nameChoices("Harbor").first?.id),
         try XCTUnwrap(service.nameChoices("Cobalt").first?.id))
    }

    private func link(_ s: MemoryService, _ from: String, _ to: String, project: UUID? = nil) throws {
        try s.add(.init(subject: from, predicate: "uses", object: to, category: .decision, projectID: project))
    }

    func testDisputedShortcutReroutesAndOnlyConfirmedRespectsEveryReview() throws {
        let s = try library()
        try link(s, "Harbor", "Cobalt")
        try s.add(.init(subject: "Harbor", predicate: "uses", object: "Cobalt",
                        category: .semantic, negated: true))
        try link(s, "Harbor", "안료")
        try link(s, "안료", "Cobalt")
        let (a,b) = try endpoints(s)
        let all = try s.routes(from: a, to: b, alternate: true)
        XCTAssertEqual(all.primary.steps.count, 1)
        XCTAssertTrue(try XCTUnwrap(all.primary.steps.first).contested)
        let clean = try s.routes(from: a, to: b, trust: .sourced, forward: true, alternate: true)
        XCTAssertEqual(clean.primary.steps.map(\.to.name), ["안료", "Cobalt"])
        XCTAssertEqual(clean.primary.skipped, 2)
        XCTAssertEqual(clean.alternate?.state, .noMatch)
        XCTAssertEqual(try s.routes(from: a, to: b, hops: 1, trust: .sourced).primary.state, .noMatch)
        XCTAssertEqual(try s.routes(from: a, to: b, trust: .confirmed).primary.state, .noMatch)
        try s.review(clean.primary.steps[0].fact, as: .confirm)
        XCTAssertEqual(try s.routes(from: a, to: b, trust: .confirmed).primary.state, .noMatch)
        try s.review(clean.primary.steps[1].fact, as: .confirm)
        let final = try s.routes(from: a, to: b, trust: .confirmed)
        XCTAssertEqual(final.primary.steps.map(\.id), clean.primary.steps.map(\.id))
        try s.review(final.primary.steps[0].fact, as: .reject)
        XCTAssertEqual(try s.routes(from: a, to: b, trust: .sourced).primary.state, .noMatch)
    }

    func testDifferentRecordsMayShareNamesButNeverEdges() throws {
        let s = try library()
        for pair in [("Harbor","Linen"),("Linen","Cobalt"),("Harbor","Twill"),("Twill","Cobalt")] {
            try link(s, pair.0, pair.1)
        }
        let (a,b) = try endpoints(s)
        let pair = try s.routes(from: a, to: b, trust: .sourced, forward: true, alternate: true)
        let alt = try XCTUnwrap(pair.alternate)
        XCTAssertEqual(alt.state, .found)
        XCTAssertEqual(alt.steps.count, 2)
        XCTAssertTrue(Set(alt.steps.map(\.id)).isDisjoint(with: pair.primary.steps.map(\.id)))
        XCTAssertEqual(Set([alt.steps[0].to.name, pair.primary.steps[0].to.name]), ["Linen","Twill"])
        let swapped = try s.routes(from: b, to: a, forward: true, alternate: true)
        XCTAssertEqual(swapped.primary.state, .noMatch)
        XCTAssertNil(swapped.alternate)
        let backward = try s.routes(from: b, to: a)
        XCTAssertEqual(backward.primary.steps.map(\.reversed), [true,true])
        XCTAssertNil(backward.alternate)
        XCTAssertThrowsError(try s.routes(from: b, to: b))
        XCTAssertThrowsError(try s.routes(from: b, to: a, hops: 0))
        XCTAssertThrowsError(try s.routes(from: b, to: a, hops: 17))
    }

    func testRecordNotVisibleInFirstTwelvePreviewsStillRulesOutAnAlternate() throws {
        let s = try library()
        var shared = Note(title: "Shared", body: "Harbor uses Cobalt.\nHarbor uses Linen.")
        try s.database.save(shared)
        // The shared claim is older than all twelve visible previews.
        let then = Date().addingTimeInterval(120)
        for i in 0..<13 {
            try s.add(.init(subject: "Harbor", predicate: "uses", object: "Cobalt", category: .semantic,
                            details: "Material \(i)", now: then))
        }
        try link(s, "Linen", "Cobalt")
        let (a,b) = try endpoints(s)
        let blocked = try s.routes(from: a, to: b, forward: true, alternate: true)
        let direct = try XCTUnwrap(blocked.primary.steps.first?.fact)
        XCTAssertEqual(direct.evidenceCount, 14)
        XCTAssertEqual(direct.evidence.count, 12)
        XCTAssertFalse(direct.evidence.contains { $0.source.id == shared.id })
        XCTAssertEqual(blocked.alternate?.state, .noMatch)
        XCTAssertEqual(blocked.alternate?.skipped, 1)
        shared.body = "Harbor uses Linen."
        try s.database.save(shared)
        let changed = try s.routes(from: a, to: b, forward: true, alternate: true)
        XCTAssertEqual(changed.alternate?.steps.map(\.to.name), ["Linen", "Cobalt"])
    }

    func testDeniedOrUnreviewedEdgesNeverMeetSourceGuardAndFutureFactsStayOut() throws {
        let s = try library()
        try s.add(.init(subject: "Harbor", predicate: "avoids", object: "Cobalt", category: .decision,
                        method: .worker))
        try s.add(.init(subject: "Harbor", predicate: "uses", object: "Cobalt", category: .decision,
                        starts: Date().addingTimeInterval(300)))
        try s.add(.init(subject: "Harbor", predicate: "needs", object: "Cobalt", category: .decision,
                        ends: Date().addingTimeInterval(-300)))
        try s.add(.init(subject: "Harbor", predicate: "stores", object: "Cobalt", category: .decision,
                        negated: true))
        let (a,b) = try endpoints(s)
        let result = try s.routes(from: a, to: b, trust: .sourced)
        XCTAssertEqual(result.primary.skipped, 2)
        XCTAssertEqual(result.primary.state, .noMatch)
        XCTAssertNotNil(result.nextTransition)
        XCTAssertEqual(try s.routes(from: a, to: b).primary.state, .found)
    }

    func testWorkCapReportsIncompleteInsteadOfDisconnected() throws {
        let s = try library()
        for letter in "abcdefghijklmnopqrstuvwxyz" {
            let item = try MemoryEntry(subject: "Harbor", predicate: "test \(letter)", object: "Cobalt",
                                       category: .semantic, method: .worker)
            try s.database.save(item)
        }
        let (a,b) = try endpoints(s)
        let result = try s.routes(from: a, to: b, trust: .confirmed, alternate: true)
        XCTAssertEqual(result.primary.state, .limited)
        XCTAssertEqual(result.primary.skipped, 24)
        XCTAssertTrue(result.primary.steps.isEmpty)
        XCTAssertNil(result.alternate)
        XCTAssertEqual(try s.routes(from: a, to: b).primary.state, .found)
    }

    func testAlternateCannotReachOtherProjectsOrExcludedRecords() throws {
        let s = try library()
        let one = Project(name: "Public"), two = Project(name: "Other")
        try s.database.save(one)
        try s.database.save(two)
        try link(s, "Harbor", "Cobalt", project: one.id)
        try link(s, "Harbor", "Linen", project: two.id)
        let entry = try MemoryEntry(subject: "Linen", predicate: "uses", object: "Cobalt",
                                    category: .decision, projectID: two.id)
        try s.add(entry)
        let (a,b) = try endpoints(s)
        var policy = try MemoryPolicy.current(s.database)
        policy.allowTools = true
        policy.toolProjectID = one.id
        try s.configure(policy)
        let tool = MemoryService(database: s.database, access: .tools)
        XCTAssertEqual(try tool.routes(from: a, to: b, alternate: true).alternate?.state, .noMatch)
        XCTAssertThrowsError(try tool.routes(from: a, to: b, project: two.id, alternate: true))
        XCTAssertEqual(try s.routes(from: a, to: b, alternate: true).alternate?.state, .found)
        try s.configure(MemoryPolicy.current(s.database).excluding(.init(entry)))
        XCTAssertEqual(try s.routes(from: a, to: b, alternate: true).alternate?.state, .noMatch)
        policy = try MemoryPolicy.current(s.database)
        policy.allowTools = false
        try s.configure(policy)
        XCTAssertThrowsError(try tool.routes(from: a, to: b, alternate: true))
    }
}
