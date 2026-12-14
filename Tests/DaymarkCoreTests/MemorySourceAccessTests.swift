import XCTest
@testable import DaymarkCore

final class MemorySourceAccessTests: XCTestCase {
    private func opened() throws -> MemoryService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Workspace.sqlite"))
        let service = MemoryService(database: db)
        var options = MemoryPolicy()
        options.enabled = true
        options.providers = Set(MemoryProvider.allCases)
        options.embedding = .init(provider: .off)
        options.allowTools = true
        try service.configure(options)
        return service
    }

    func testSourceRowsAndDetailsStayInProject() throws {
        let service = try opened()
        let a = Project(name: "Market")
        let b = Project(name: "Museum")
        let db = service.database
        try db.save(a)
        try db.save(b)
        let entry = try MemoryEntry(subject: "Willow", predicate: "uses", object: "Blue ink",
                                    category: .decision, projectID: a.id)
        try service.add(entry)
        let row = try XCTUnwrap(service.sources(project: a.id, search: "Willow").first)
        XCTAssertEqual(row.key, .init(entry))
        XCTAssertEqual(try service.sources(project: b.id, search: "Willow"), [])
        let item = try service.sourceDetail(row.key, project: a.id)
        XCTAssertEqual(item.entry, entry)
        XCTAssertEqual(item.facts.first?.object.name, "Blue ink")
        XCTAssertEqual(item.facts.count, 1)
        XCTAssertThrowsError(try service.sourceDetail(row.key, project: b.id))
        let tools = MemoryService(database: db, access: .tools)
        XCTAssertThrowsError(try tools.sourceDetail(row.key))
        XCTAssertThrowsError(try tools.sources())
        let export = try service.export(project: a.id)
        XCTAssertEqual(export, try service.export(project: a.id))
        XCTAssertFalse(String(decoding: try service.export(project: b.id), as: UTF8.self).contains("Blue ink"))
        try service.remove(entry)
        XCTAssertThrowsError(try service.sourceDetail(row.key))
    }

    func testApprovalPickerDoesNotChangeAuthorizations() throws {
        let service = try opened()
        let db = service.database
        var diary = DiaryEntry(day: Date())
        diary.title = "Field sketches"
        diary.text = "Iris uses Gouache."
        try db.save(diary)
        var run = AgentRun(title: "Review the grain", agent: "Local", provider: .omlx)
        run.status = .completed
        run.output = "Iris uses the second proof."
        try db.save(run)
        var active = AgentRun(title: "Still working", agent: "Local", provider: .omlx)
        active.status = .running
        try db.save(active)
        let chosen = try XCTUnwrap(service.privateChoices(.diary).first)
        XCTAssertEqual(chosen.permission, try db.memoryPermission(for: .init(diary)))
        XCTAssertEqual(try service.privateChoices(.sessions).map(\.permission.source.id), [run.id])
        XCTAssertThrowsError(try service.privateChoices(.library))
        XCTAssertThrowsError(try MemoryService(database: db, access: .tools).privateChoices(.diary))
        XCTAssertThrowsError(try service.sourceDetail(.init(diary)))
        XCTAssertEqual(try service.sources().count, 0)
        try service.configure(MemoryPolicy.current(db).allow(chosen.permission))
        XCTAssertEqual(try service.sourceDetail(.init(diary)).summary.revision, chosen.permission.revision)
        diary.text = "Revised private passage"
        try db.save(diary)
        XCTAssertThrowsError(try service.sourceDetail(.init(diary)))
        XCTAssertNotEqual(try service.privateChoices(.diary).first?.permission, chosen.permission)
        XCTAssertEqual(try service.sources().count, 0)
    }

    func testOldSearchConsentAndDifferentProjectMergeTargetsFailClosed() async throws {
        let service = try opened()
        let db = service.database
        let project = Project(name: "Wildflowers")
        try db.save(project)
        for (name, scope) in [("Morning", nil as UUID?), ("Dawn", nil), ("Sunrise", project.id)] {
            try service.add(MemoryEntry(subject: name, predicate: "uses", object: "Slate", category: .semantic, projectID: scope))
        }
        let entity = try XCTUnwrap(service.entities(named: "Morning").first)
        XCTAssertEqual(try service.mergeTargets(for: entity, named: "dawn", project: nil).first?.name, "Dawn")
        XCTAssertEqual(try service.mergeTargets(for: entity, named: "Sunrise", project: nil), [])
        let old = try MemoryPolicy.current(db)
        _ = try await service.retrieve(.init("Dawn"), expectedPolicy: old.revision)
        try service.configure(old)
        do {
            _ = try await service.retrieve(.init("Dawn"), approveServerQuery: true, expectedPolicy: old.revision)
            XCTFail("An old approval must not transfer to a new destination.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("permissions changed"))
        }
        XCTAssertEqual(try service.receipts().count, 0)
    }
}
