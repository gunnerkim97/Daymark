import XCTest
@testable import DaymarkCore

final class MemoryRunScopeTests: XCTestCase {
    private struct Switches: Record {
        static let kind = "preferences"
        var id = UUID()
        var disabled: [String]
    }

    private struct Fixture {
        let service: MemoryService
        var db: Database { service.database }
        let a: Project
        let b: Project
        var work: WorkItem
        var run: AgentRun
        func permission() throws -> MemoryPermission { try db.memoryPermission(for: .init(run)) }
        func approve() throws { try service.configure(MemoryPolicy.current(db).allow(permission())) }
        func export() throws -> String { String(decoding: try service.export(), as: UTF8.self) }
    }

    private func fixture() throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("RunScope.sqlite"))
        let a = Project(name: "Print studio"), b = Project(name: "Shipping")
        var work = WorkItem(title: "Check proof")
        work.projectID = a.id
        var run = AgentRun(title: "Inspect", agent: "Example", provider: .omlx)
        run.taskID = work.id
        run.status = .completed
        run.output = "Canaryiris uses Heliotrope."
        try db.save(a)
        try db.save(b)
        try db.save(work)
        try db.save(run)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .tasks, .sessions, .diary]
        policy.allowTools = true
        policy.toolProjectID = b.id
        policy.embedding = .init(provider: .off)
        let service = MemoryService(database: db)
        try service.configure(policy)
        return Fixture(service: service, a: a, b: b, work: work, run: run)
    }

    func testApprovalDoesNotTravelWithTask() async throws {
        var f = try fixture()
        try f.approve()
        let old = try f.permission()
        let tools = MemoryService(database: try Database(url: f.db.url), access: .tools)
        let first = try await f.service.retrieve(.init("Canaryiris", project: f.a.id))
        XCTAssertTrue(first.context.contains("Heliotrope"))
        XCTAssertTrue(try tools.entities(named: "Canaryiris").isEmpty)
        f.work.projectID = f.b.id
        try tools.database.save(f.work)
        let new = try f.permission()
        XCTAssertEqual(old.revision, new.revision)
        XCTAssertNotEqual(old, new)
        XCTAssertEqual(try f.service.privateChoices(.sessions).first?.permission, new)
        XCTAssertTrue(try tools.entities(named: "Canaryiris").isEmpty)
        XCTAssertFalse(try f.export().contains("Heliotrope"))
        XCTAssertFalse(try f.service.explain(first.receipt.id).context.contains("Heliotrope"))
        XCTAssertThrowsError(try f.service.sourceDetail(.init(f.run)))
        try f.approve()
        XCTAssertEqual(try tools.entities(named: "Canaryiris").count, 1)
        XCTAssertTrue(try f.service.entities(named: "Canaryiris", project: f.a.id).isEmpty)
    }

    func testPreviewIsDesktopOnlyTemporaryAndScopeCheckedAtSave() throws {
        var f = try fixture()
        let policy = try MemoryPolicy.current(f.db), choice = try f.permission()
        let key = MemorySourceKey(f.run)
        let scope = try MemoryScope(f.db, access: .desktop, previewing: choice)
        var reader = MemorySourceReader(workspace: f.db, scope: scope)
        let row = try XCTUnwrap(f.db.memoryRow(key))
        XCTAssertEqual(try reader.project(row)?.project, f.a.id)
        XCTAssertFalse(try f.export().contains("Heliotrope"))
        XCTAssertEqual(try MemoryPolicy.current(f.db), policy)
        XCTAssertThrowsError(try MemoryScope(f.db, access: .tools, previewing: choice))
        XCTAssertThrowsError(try MemoryScope(f.db, access: .assistant, previewing: choice))
        f.work.projectID = f.b.id
        try Database(url: f.db.url).save(f.work)
        XCTAssertThrowsError(try MemoryScope(f.db, access: .desktop, previewing: choice))
        XCTAssertThrowsError(try f.service.configure(policy.allow(choice)))
        XCTAssertEqual(try MemoryPolicy.current(f.db), policy)
    }

    func testPriorApprovalWithSameSourceAndRevisionCannotMaskAStaleReapproval() throws {
        var f = try fixture()
        try f.approve()
        let old = try MemoryPolicy.current(f.db)
        f.work.projectID = f.b.id
        try f.db.save(f.work)
        let proposed = try old.allow(f.permission())
        f.work.projectID = nil
        try f.db.save(f.work)
        XCTAssertThrowsError(try f.service.configure(proposed))
        XCTAssertEqual(try MemoryPolicy.current(f.db), old)
        XCTAssertFalse(try f.export().contains("Heliotrope"))
        try f.approve()
        XCTAssertTrue(try f.export().contains("Heliotrope"))
        f.work.projectID = f.b.id
        try f.db.save(f.work)
        XCTAssertFalse(try f.export().contains("Heliotrope"))
    }

    func testMovingAConversationRequiresEachGrantAgain() throws {
        var f = try fixture()
        var response = AgentRun(title: "Continue", agent: "Example", provider: .omlx)
        response.status = .completed
        response.taskID = f.work.id
        response.parentRunID = f.run.id
        response.output = "Canarycress uses Ultramarine."
        try f.db.save(response)
        func allowReply() throws {
            let grant = try f.db.memoryPermission(for: .init(response))
            try f.service.configure(MemoryPolicy.current(f.db).allow(grant))
        }
        try f.approve()
        try allowReply()
        XCTAssertTrue(try f.export().contains("Ultramarine"))
        f.work.projectID = f.b.id
        try f.db.save(f.work)
        try allowReply()
        XCTAssertFalse(try f.export().contains("Ultramarine"))
        try f.approve()
        XCTAssertTrue(try f.export().contains("Ultramarine"))
    }

    func testDisabledMissingOrPrivateParentBlocksGrantAndAStaleGrantCanBeRevoked() throws {
        var f = try fixture()
        var flags = Switches(disabled: ["projects"])
        try f.db.save(flags)
        XCTAssertThrowsError(try f.approve())
        flags.disabled = ["tasks"]
        try f.db.save(flags)
        XCTAssertThrowsError(try f.approve())
        flags.disabled = ["agents"]
        try f.db.save(flags)
        XCTAssertThrowsError(try f.approve())
        flags.disabled = []
        try f.db.save(flags)
        f.work.tags = ["#비공개"]
        try f.db.save(f.work)
        XCTAssertThrowsError(try f.approve())
        f.work.tags = []
        try f.db.save(f.work)
        try f.db.delete(Project.self, id: f.a.id)
        XCTAssertThrowsError(try f.approve())
        try f.db.save(f.a)
        try f.db.delete(WorkItem.self, id: f.work.id)
        let orphan = try XCTUnwrap(f.service.privateChoices(.sessions).first)
        XCTAssertFalse(orphan.hasRequiredAssignment)
        XCTAssertThrowsError(try f.approve())
        try f.db.save(f.work)
        try f.approve()
        XCTAssertTrue(try f.export().contains("Heliotrope"))
        try f.db.delete(Project.self, id: f.a.id)
        XCTAssertFalse(try f.export().contains("Heliotrope"))
        try f.service.configure(MemoryPolicy.current(f.db).excluding(.init(f.run)))
        XCTAssertTrue(try MemoryPolicy.current(f.db).approved.isEmpty)
    }

    func testStaleRunAndDiaryRevisionsRollBackTogether() throws {
        var f = try fixture()
        var entry = DiaryEntry(day: Date())
        entry.text = "Canarybirch uses Ash."
        try f.db.save(entry)
        let policy = try MemoryPolicy.current(f.db)
        let first = try f.permission()
        let diary = try f.db.memoryPermission(for: .init(entry))
        f.run.output = "Changed text"
        try f.db.save(f.run)
        XCTAssertThrowsError(try f.service.configure(policy.allow(diary).allow(first)))
        XCTAssertEqual(try MemoryPolicy.current(f.db), policy)
        entry.text = "Edited writing"
        try f.db.save(entry)
        XCTAssertThrowsError(try f.service.configure(policy.allow(diary).allow(f.permission())))
        XCTAssertEqual(try MemoryPolicy.current(f.db), policy)
    }

    func testLegacyGrantsRequireReviewEvenWithAnOtherwiseMatchingCatalog() throws {
        let f = try fixture()
        try f.approve()
        XCTAssertTrue(try f.export().contains("Heliotrope"))
        var policy = try MemoryPolicy.current(f.db)
        let grant = try f.permission()
        let previous = MemoryPermission(source: grant.source, revision: grant.revision)
        let encoded = try Database.encoder().encode(previous)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("projectBinding"))
        let decoded = try Database.decoder().decode(MemoryPermission.self, from: encoded)
        XCTAssertNil(decoded.projectBinding)
        XCTAssertFalse(MemoryPrivateChoice(permission: decoded, title: "Earlier approval", date: "").hasRequiredAssignment)
        policy.approved = [decoded]
        try f.db.save(policy)
        // Reproduce a checkpoint made when only the raw run digest was used.
        let modules = policy.providers.map(\.rawValue).sorted().joined(separator: ",")
        let oldScope = MemoryKey.make("g", "5-value-objects", policy.revision.uuidString, modules,
                                      grant.source.key + "-" + grant.revision, "", "10001", f.b.id.uuidString,
                                      policy.embedding.identity, TimeZone.current.identifier)
        let catalog = try MemoryCatalog(f.db)
        try catalog.db.memoryQuery("UPDATE checkpoint SET body=json_set(body,'$.scan.scope',?)", [oldScope])
        XCTAssertEqual(try catalog.state()?.scan.scope, oldScope)
        let reopened = MemoryService(database: try Database(url: f.db.url))
        XCTAssertTrue(try reopened.synchronize().rebuilt)
        XCTAssertFalse(try f.export().contains("Heliotrope"))
        try f.approve()
        XCTAssertTrue(try f.export().contains("Heliotrope"))
    }

    func testRenamingAProjectKeepsTheSameBinding() throws {
        let f = try fixture()
        try f.approve()
        let grant = try f.permission()
        var project = f.a
        project.name = "New studio name"
        try f.db.save(project)
        XCTAssertEqual(try f.permission(), grant)
        XCTAssertTrue(try f.export().contains("Heliotrope"))
        let data = try Database.encoder().encode(grant)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(project.name))
        XCTAssertFalse(text.contains(f.run.output))
        XCTAssertFalse(text.contains(project.id.uuidString))
    }
}
