import XCTest
@testable import DaymarkCore

final class MemoryTagTests: XCTestCase {
    private func workspace(allowTools: Bool = true) throws -> (MemoryService, MemoryCatalog) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let service = MemoryService(database: try Database(url: folder.appendingPathComponent("Privacy.sqlite")))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.tasks, .library, .goals]
        policy.embedding = .init(provider: .off)
        policy.allowTools = allowTools
        try service.configure(policy)
        return (service, try MemoryCatalog(service.database))
    }

    func testEditorAndCSVKeepWholeTagPrivacyAcrossModules() throws {
        let (service, _) = try workspace()
        let db = service.database
        let day = try XCTUnwrap(TaskCapture.date("2024-02-28"))
        let plan = TogetherPlan.sixDays(after: day)
        let watch = WatchPolicy(disabled: [], exclusions: [])
        let paper = PaperReturnPolicy(disabled: [], exclusions: [])
        let examples = ["비공개", "#비공개", "＃비공개", " ＃" + "비공개".decomposedStringWithCanonicalMapping,
                        "# ＃비공개", "##Private", "＃ＰＲＩＶＡＴＥ", " # nO-meMoRY "]
        let tasks = examples.map { tag -> WorkItem in
            var item = WorkItem(title: "Private inventory")
            item.day = plan.first
            item.tags = ["print", tag]
            return item
        }
        let csv = try ArchiveCSV.encode(tasks: tasks, projects: [])
        var ignored = [String]()
        let imported = try ArchiveCSV.decode(csv, existing: .init(), ignored: &ignored)
        XCTAssertEqual(imported.tasks.map(\.tags), tasks.map(\.tags))
        for item in imported.tasks {
            try db.storeTask(item)
            XCTAssertFalse(watch.task(item))
            XCTAssertFalse(paper.permits(item))
            var attached = Note(title: "Linked draft", body: "Restricted uses Crimson.")
            attached.taskID = item.id
            try LibraryDocuments.save(attached, replacing: nil, in: db)
            XCTAssertFalse(watch.note(attached, assigned: item))
            var standalone = Note(title: "Edited draft", body: "Hidden uses Scarlet.")
            standalone.tags = LibraryDocuments.tags(item.tags.joined(separator: ", "))
            try LibraryDocuments.save(standalone, replacing: nil, in: db)
            XCTAssertFalse(watch.note(standalone, assigned: nil))
        }
        let board = try XCTUnwrap(TogetherBoard(plan: plan, schedule: .init(now: day, tasks: imported.tasks)))
        let option = try XCTUnwrap(board.options.first)
        XCTAssertEqual(option.work.count, examples.count)
        XCTAssertTrue(option.work.allSatisfy { $0.lock == .hidden && $0.title == "Private task" })
        XCTAssertFalse(board.preview(start: option.start).canReview)
        let before = BeforeService(database: db)
        let first = try XCTUnwrap(db.all(WorkItem.self).first)
        let preview = try before.preview(task: first, condition: .tag("print"), moment: .focus,
                                         instruction: .personal("Review the proof."))
        let rule = try before.save(preview).saved
        try before.share(true, rule: rule)
        let visible = try before.board().pending
        XCTAssertEqual(visible.count, examples.count)
        XCTAssertTrue(visible.allSatisfy(\.sensitive))
        XCTAssertEqual(try before.sharedCounts().openTasks, 0)
        XCTAssertTrue(try service.timeline().isEmpty)
        var publicNote = Note(title: "Ordinary tag", body: "Public uses Cerulean.")
        publicNote.tags = ["비공개자료", "Private-project", "public#private", "no-memory-later"]
        try LibraryDocuments.save(publicNote, replacing: nil, in: db)
        XCTAssertTrue(watch.note(publicNote, assigned: nil))
        XCTAssertFalse(try service.timeline().isEmpty)
    }

    private func legacyCheckpoint(_ service: MemoryService, _ catalog: MemoryCatalog) throws {
        // Simulate a current source scan produced by the previous tag
        // rules. No source has a pending seq delta at the next open.
        let state = try XCTUnwrap(catalog.state())
        let scope = try MemoryScope(service.database, access: .desktop)
        let scan = try MemoryScan(service.database, scope)
        try catalog.save(.init(scan: scan, generation: catalog.index.stats().generation, nextChange: state.nextChange,
                               synced: state.synced, affected: state.affected, indexed: state.indexed,
                               tagScreen: nil))
        XCTAssertNil(try catalog.state()?.tagScreen)
    }

    func testLegacyCatalogRechecksDependenciesBeforeFirstWarmRead() async throws {
        let (service, catalog) = try workspace()
        let db = service.database
        var task = WorkItem(title: "Strawberry")
        var linked = Note(title: "Linked", body: "Wheelbarrow uses Bronze.")
        linked.taskID = task.id
        var imported = Note(title: "Imported", body: "Sculpture uses Vermilion.")
        var goal = OutcomeGoal(title: "Porcelain", start: Date(), end: Date().addingTimeInterval(86_400),
                               targets: [.init(name: "Pottery", source: .tasks, to: 3, tag: "demo")])
        try db.save(task)
        try db.save(linked)
        try db.save(imported)
        try db.save(goal)
        try db.save(Note(title: "Public", body: "Mayfair uses Turquoise."))
        var reply = AgentRun(title: "Review", agent: "Synthetic", provider: .omlx)
        reply.status = .completed
        reply.noteIDs = [linked.id]
        reply.output = "Linen uses Saffron."
        try db.save(reply)
        let permission = try db.memoryPermission(for: .init(reply))
        var policy = try MemoryPolicy.current(db).allow(permission)
        policy.providers.insert(.sessions)
        try service.configure(policy)
        let approved = try await service.retrieve(.init("Linen", limit: 1))
        XCTAssertTrue(approved.context.contains("Saffron"))
        let publicResult = try await service.retrieve(.init("Mayfair", limit: 1))
        XCTAssertTrue(publicResult.context.contains("Turquoise"))
        let saved = try await service.retrieve(.init("Wheelbarrow", limit: 1))
        XCTAssertTrue(saved.context.contains("Bronze"))
        let question = try await service.checkFollow("Wheelbarrow")
        let followed = try service.acceptFollow(question)
        XCTAssertFalse(question.rows.isEmpty)
        // Simulate an older index with two cached vectors. No model is used.
        let keep = try XCTUnwrap(publicResult.facts.first)
        let remove = try XCTUnwrap(saved.facts.first)
        for (fact, key) in [(keep, "kept"), (remove, "withdrawn")] {
            var vector = [Float](repeating: 0, count: 384)
            vector[key == "kept" ? 0 : 1] = 1
            try catalog.storeVector(vector, key: key)
            try catalog.db.memoryQuery("INSERT INTO representations VALUES (?,0,?)", [fact.id, key])
            try catalog.index.apply(upsert: [fact.edge(vectors: [vector])])
        }
        XCTAssertEqual(try catalog.index.stats().vectors, 2)
        task.tags = ["＃비공개"]
        imported.tags = ["#비공개"]
        goal.targets[0].tag = "＃" + "비공개".decomposedStringWithCanonicalMapping
        try db.save(task)
        try db.save(imported)
        try db.save(goal)
        try legacyCheckpoint(service, catalog)
        let tools = MemoryService(database: try Database(url: db.url), access: .tools)
        let check = try tools.checkReceipt(saved.receipt.id)
        XCTAssertEqual(check.items.map(\.status), [.unavailable])
        XCTAssertTrue(check.context.isEmpty)
        XCTAssertEqual(try tools.explain(publicResult.receipt.id).context, publicResult.context)
        let updated = try await service.checkFollow(followed)
        XCTAssertTrue(updated.rows.isEmpty)
        XCTAssertFalse(updated.left.isEmpty)
        XCTAssertEqual(try catalog.state()?.tagScreen, MemoryCatalog.tagScreenVersion)
        XCTAssertEqual(try catalog.state()?.affected, 5)
        XCTAssertTrue(try tools.explain(approved.receipt.id).context.isEmpty)
        XCTAssertEqual(try MemoryPolicy.current(db).approved, [permission])
        XCTAssertEqual(try catalog.index.stats().vectors, 1)
        XCTAssertEqual(try catalog.values("SELECT key FROM embeddings"), ["kept"])
        XCTAssertEqual(try catalog.values("SELECT fact FROM representations"), [keep.id])
        XCTAssertEqual(try catalog.count("SELECT COUNT(*) FROM catalog WHERE occurrences>0"), 1)
        XCTAssertEqual(try db.get(Note.self, id: imported.id)?.tags, ["#비공개"])
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id)?.tags, ["＃비공개"])
        let repeatSync = try service.synchronize()
        XCTAssertFalse(repeatSync.rebuilt)
        XCTAssertEqual(repeatSync.changedSources, 0)
    }

    func testUnauthorizedClientCannotMarkLegacyCatalogAsScreened() async throws {
        let (service, catalog) = try workspace(allowTools: false)
        try service.database.save(Note(title: "Public", body: "Mosaic uses Ochre."))
        let saved = try await service.retrieve(.init("Mosaic"))
        try legacyCheckpoint(service, catalog)
        let generation = try catalog.index.stats().generation
        let tools = MemoryService(database: service.database, access: .tools)
        XCTAssertThrowsError(try tools.checkReceipt(saved.receipt.id))
        XCTAssertNil(try catalog.state()?.tagScreen)
        XCTAssertEqual(try service.explain(saved.receipt.id).context, saved.context)
        XCTAssertEqual(try catalog.state()?.tagScreen, MemoryCatalog.tagScreenVersion)
        XCTAssertEqual(try catalog.state()?.affected, 0)
        XCTAssertEqual(try catalog.index.stats().generation, generation)
    }
}
