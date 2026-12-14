import XCTest
@testable import DaymarkCore

final class MemoryTraceTests: XCTestCase {
    private func library() throws -> MemoryService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Trace.sqlite"))
        var options = MemoryPolicy()
        options.enabled = true
        options.providers = [.statements, .projects, .library]
        options.embedding = .init(provider: .off)
        let service = MemoryService(database: db)
        try service.configure(options)
        return service
    }

    func testPrefixIsLiteralCaseAndWidthInsensitiveAcrossLanguages() throws {
        let service = try library()
        for name in ["Min", "Mina", "Mi%na", "Mi_na", "민서", "민재", "이름", "木版", "🧶 yarn"] {
            try service.add(.init(subject: name, predicate: "uses", object: "Indigo", category: .semantic))
        }
        XCTAssertEqual(try service.nameChoices("  ＭＩＮ ").map(\.name), ["Min", "Mina"])
        XCTAssertEqual(try service.nameChoices("mI%").map(\.name), ["Mi%na"])
        XCTAssertEqual(try service.nameChoices("mi_").map(\.name), ["Mi_na"])
        XCTAssertEqual(try service.nameChoices("민").map(\.name), ["민서", "민재"])
        XCTAssertEqual(try service.nameChoices("木").first?.name, "木版")
        XCTAssertEqual(try service.nameChoices("🧶").first?.name, "🧶 yarn")
        XCTAssertEqual(try service.nameChoices("indigo").count, 1)
        XCTAssertEqual(try service.nameChoices("mi", limit: 2).count, 2)
        XCTAssertEqual(try service.nameChoices("", limit: 3).count, 3)
        XCTAssertThrowsError(try MemoryService(database: service.database, access: .tools).nameChoices(""))
    }

    func testTraceKeepsOriginalDirectionConflictAndReviewState() throws {
        let service = try library()
        try service.add(.init(subject: "Portraits", predicate: "has owner", object: "Mina", category: .decision))
        try service.add(.init(subject: "Portraits", predicate: "has owner", object: "Sol", category: .decision))
        try service.add(.init(subject: "Portraits", predicate: "use", object: "Gold leaf",
                              category: .semantic, negated: true, method: .worker))
        let start = try XCTUnwrap(service.nameChoices("Mi").first)
        let end = try XCTUnwrap(service.nameChoices("gold").first)
        let steps = try service.trace(from: start.id, to: end.id)
        XCTAssertEqual(steps.map(\.from.name), ["Mina", "Portraits"])
        XCTAssertEqual(steps.map(\.to.name), ["Portraits", "Gold leaf"])
        XCTAssertEqual(steps.map(\.reversed), [true, false])
        XCTAssertEqual(steps.map(\.contested), [true, false])
        XCTAssertEqual(steps.first?.fact.statement, "Portraits has owner Mina")
        XCTAssertEqual(steps.last?.fact.negated, true)
        XCTAssertEqual(steps.last?.fact.trust, .proposal)
        XCTAssertEqual(try service.path(from: start.id, to: end.id), steps.map(\.fact))
        XCTAssertTrue(try service.trace(from: start.id, to: end.id, hops: 1).isEmpty)
        XCTAssertThrowsError(try service.trace(from: start.id, to: start.id))
        XCTAssertThrowsError(try service.trace(from: start.id, to: end.id, hops: 17))
        let last = try XCTUnwrap(steps.last)
        try service.review(last.fact, as: .reject)
        XCTAssertTrue(try service.trace(from: start.id, to: end.id).isEmpty)
        XCTAssertTrue(try service.nameChoices("gold").isEmpty)
    }

    func testTraceStaysInScopeAfterRevocationAndReindex() throws {
        let service = try library()
        let a = Project(name: "Print")
        let b = Project(name: "Paper")
        try service.database.save(a)
        try service.database.save(b)
        let entry = try MemoryEntry(subject: "Bluebird", predicate: "needs", object: "Azure",
                                    category: .prospective, projectID: a.id)
        try service.add(entry)
        try service.add(.init(subject: "Azure", predicate: "uses", object: "Linen", category: .semantic,
                              projectID: b.id))
        let start = try XCTUnwrap(service.nameChoices("Blue", project: a.id).first)
        let end = try XCTUnwrap(service.nameChoices("Linen", project: b.id).first)
        XCTAssertTrue(try service.nameChoices("Blue", project: b.id).isEmpty)
        XCTAssertTrue(try service.trace(from: start.id, to: end.id, project: a.id).isEmpty)
        XCTAssertEqual(try service.trace(from: start.id, to: end.id).count, 2)
        var policy = try MemoryPolicy.current(service.database)
        policy.allowTools = true
        policy.toolProjectID = a.id
        try service.configure(policy)
        let tool = MemoryService(database: service.database, access: .tools)
        XCTAssertTrue(try tool.trace(from: start.id, to: end.id).isEmpty)
        XCTAssertThrowsError(try tool.trace(from: start.id, to: end.id, project: b.id))
        try service.configure(MemoryPolicy.current(service.database).excluding(.init(entry)))
        XCTAssertTrue(try service.nameChoices("Blue").isEmpty)
        XCTAssertTrue(try service.trace(from: start.id, to: end.id).isEmpty)
        _ = try service.synchronize(rebuild: true)
        XCTAssertTrue(try service.nameChoices("Blue").isEmpty)
    }

    func testAliasesOfferOneIdentityAndFormerNamesDoNotReappear() throws {
        let service = try library()
        try service.add(.init(subject: "Willow", predicate: "uses", object: "Rose", category: .semantic))
        try service.add(.init(subject: "Willow studio", predicate: "prefers", object: "Wood", category: .preference))
        try service.add(.init(subject: "Friday", predicate: "needs", object: "Dinner", category: .prospective,
                              ends: Date().addingTimeInterval(-3600)))
        let a = try XCTUnwrap(service.entities(named: "Willow studio").first)
        let b = try XCTUnwrap(service.entities(named: "Willow").first)
        _ = try service.merge(a, into: b)
        XCTAssertEqual(try service.nameChoices("willow").map(\.id), [b.id])
        XCTAssertEqual(try service.nameChoices("willow s").map(\.id), [b.id])
        XCTAssertTrue(try service.nameChoices("fri").isEmpty)
        XCTAssertFalse(try service.nameChoices("").contains { $0.name == "Dinner" })
    }

    func testRecordStatusesAreVisibleWithoutJoiningUnrelatedProjects() throws {
        let service = try library()
        let first = Project(name: "Ferry portraits")
        let second = Project(name: "Bookbinding class")
        try service.database.save(first)
        try service.database.save(second)
        let a = MemoryEntity.record(.project, first.name, first.id)
        let b = MemoryEntity.record(.project, second.name, second.id)
        for rebuild in [false, true] {
            _ = try service.synchronize(rebuild: rebuild)
            let hits = try service.expand(a.id, hops: 4)
            let status = try XCTUnwrap(hits.first?.fact)
            XCTAssertEqual(status.object.name, "Active")
            XCTAssertEqual(hits.count, 1)
            XCTAssertEqual(try service.path(from: a.id, to: status.object.id), [status])
            XCTAssertEqual(try service.path(from: a.id, to: b.id), [])
            XCTAssertEqual(try service.trace(from: b.id, to: a.id), [])
        }
    }
}
