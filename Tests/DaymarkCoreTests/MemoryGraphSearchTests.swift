import XCTest
import Darwin
@testable import DaymarkCore

final class MemoryGraphSearchTests: XCTestCase {
    private func workspace() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("Search.sqlite"))
    }

    private func setup(_ db: Database, _ providers: Set<MemoryProvider> = [.tasks, .library]) throws -> MemoryService {
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = providers
        policy.embedding = .init(provider: .off)
        try db.save(policy)
        return MemoryService(database: db)
    }

    func testSearchUsesTheLinkedRecordAndPreservesDirection() throws {
        let db = try workspace()
        let service = try setup(db)
        var work = WorkItem(title: "Schedule studio visit")
        work.day = DiaryDay.date("2026-03-02")
        work.completedAt = Date(timeIntervalSince1970: 1_600_000_000)
        let sketches = Note(title: "Reference sketches")
        var survey = Note(title: "Orchard survey", body: "Check the mulberry trees.")
        survey.taskID = work.id
        survey.links = [sketches.id]
        survey.tags = ["과수원"]
        try db.save(work)
        try db.save(sketches)
        try db.save(survey)
        try db.save(Note(title: sketches.title))
        try service.synchronize()

        let page = try service.graphSearch("Orchard")
        XCTAssertEqual(page.status, .ready)
        XCTAssertEqual(Set(page.results.map(\.hit.id)), [sketches.id, work.id])
        let task = try XCTUnwrap(page.results.first { $0.hit.kind == .task })
        XCTAssertEqual(task.hit.day, work.day)
        XCTAssertTrue(task.hit.done)
        XCTAssertEqual(task.detail, "Task for Orchard survey")
        XCTAssertEqual(page.results.first { $0.hit.kind == .note }?.detail, "Linked from Orchard survey")
        let reverse = try service.graphSearch("studio", only: .note).results
        XCTAssertEqual(reverse.map(\.hit.id), [survey.id])
        XCTAssertEqual(reverse.first?.detail, "About Schedule studio visit")
        XCTAssertEqual(try service.graphSearch("mulberry", only: .task, limit: 1).results.map(\.hit.id), [work.id])
        XCTAssertEqual(try service.graphSearch("#과수원", only: .note).results.map(\.hit.id), [sketches.id])
        XCTAssertTrue(try service.graphSearch("mulberry impossible").results.isEmpty)
        XCTAssertTrue(try service.graphSearch("Orchard", only: .project).results.isEmpty)
        XCTAssertTrue(try service.graphSearch("Orchard", limit: 0).results.isEmpty)
        XCTAssertTrue(try service.graphSearch("").results.isEmpty)
        work.title = "Orchard visit"
        try db.save(work)
        try service.synchronize()
        let matching = try service.graphSearch("Orchard").results
        XCTAssertEqual(Set(matching.map(\.hit.id)), [sketches.id, survey.id, work.id])
        XCTAssertEqual(matching.first?.hit.id, sketches.id)
    }

    func testGraphRequiresCurrentIndexAndWritesNeitherReceiptsNorRepairs() throws {
        let db = try workspace()
        let service = MemoryService(database: db)
        let path = MemoryCatalog.directory(db).path
        XCTAssertEqual(try service.graphSearch("proof").status, .needsSetup)
        _ = try setup(db)
        let work = WorkItem(title: "Proof")
        var note = Note(title: "Versions")
        note.taskID = work.id
        try db.save(work)
        try db.save(note)
        XCTAssertEqual(try service.graphSearch("proof").status, .unavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        try service.synchronize()
        let store = try MemoryCatalog(db)
        let before = try store.state()
        let catalogVersion = store.db.version
        let result = try service.graphSearch("proof")
        XCTAssertEqual(result.results.map(\.hit.id), [note.id])
        XCTAssertEqual(result.version, db.version)
        XCTAssertEqual(try store.count("SELECT COUNT(*) FROM receipts"), 0)
        XCTAssertEqual(store.db.version, catalogVersion)
        let other = try Database(url: db.url)
        note.title = "New version"
        try other.save(note)
        XCTAssertNotEqual(result.version, db.version)
        XCTAssertEqual(try service.graphSearch("proof").status, .unavailable)
        XCTAssertEqual(try store.state()?.synced, before?.synced)
        try service.synchronize()
        XCTAssertEqual(try service.graphSearch("proof").results.first?.hit.title, note.title)
        try other.delete(WorkItem.self, id: work.id)
        XCTAssertEqual(try service.graphSearch("version").status, .unavailable)
        try service.synchronize()
        XCTAssertTrue(try service.graphSearch("version").results.isEmpty)
        try store.index.reset()
        XCTAssertEqual(try service.graphSearch("version").status, .unavailable)
    }

    func testPrivateAndDisabledSourcesCannotSeedOrReceiveSearchResults() throws {
        struct Switches: Record {
            static let kind = "preferences"
            var id = UUID()
            var disabled: [String]
        }
        let db = try workspace()
        let service = try setup(db, [.tasks, .library, .sessions])
        let work = WorkItem(title: "Binding")
        var note = Note(title: "Paper samples")
        note.taskID = work.id
        var hidden = Note(title: "Unpublished sketches")
        hidden.taskID = work.id
        hidden.tags = ["#비공개"]
        var excluded = Note(title: "Contract")
        excluded.taskID = work.id
        var run = AgentRun(title: "Classified summary", agent: "Fixture", provider: .omlx)
        run.taskID = work.id
        run.status = .completed
        run.output = "Synthetic seaglass"
        try db.save(work)
        try db.save(note)
        try db.save(hidden)
        try db.save(excluded)
        try db.save(run)
        let grant = try db.memoryPermission(for: .init(run))
        try service.configure(MemoryPolicy.current(db).allow(grant).excluding(.init(excluded)))
        try service.synchronize()
        XCTAssertFalse(try service.sourceDetail(.init(run)).facts.isEmpty)
        for query in ["Unpublished", "Contract", "Classified", "seaglass"] {
            XCTAssertTrue(try service.graphSearch(query).results.isEmpty)
        }
        XCTAssertEqual(try service.graphSearch("Binding").results.map(\.hit.id), [note.id])
        XCTAssertTrue(try service.graphSearch("Binding", disabledModules: ["library"]).results.isEmpty)
        XCTAssertTrue(try service.graphSearch("Paper", disabledModules: ["memory"]).results.isEmpty)
        XCTAssertThrowsError(try MemoryService(database: db, access: .tools).graphSearch("Binding"))
        XCTAssertThrowsError(try MemoryService(database: db, access: .assistant).graphSearch("Binding"))
        try db.save(Switches(disabled: ["library"]))
        XCTAssertTrue(try service.graphSearch("Paper").results.isEmpty)
        try service.synchronize()
        XCTAssertTrue(try service.graphSearch("Binding").results.isEmpty)
    }

    func testOnlyActiveRecordEdgesAreReturnedAndScopePrecedesTheLimit() throws {
        let db = try workspace()
        let service = try setup(db, [.tasks, .projects, .library, .research])
        let project = Project(name: "Handbook")
        var proof = WorkItem(title: "Check proofs")
        var binder = WorkItem(title: "Bind copies")
        proof.projectID = project.id
        binder.projectID = project.id
        binder.waitsFor = [proof.id]
        let question = ResearchQuestion(title: "Which glue?", taskID: binder.id)
        try db.save(project)
        try db.save(proof)
        try db.save(binder)
        try db.save(question)
        for number in 0..<25 {
            var note = Note(title: "Sample \(number)")
            note.taskID = binder.id
            try db.save(note)
        }
        try service.synchronize()
        XCTAssertEqual(try service.graphSearch("Bind", only: .question, limit: 1).results.map(\.hit.id), [question.id])
        XCTAssertEqual(try service.graphSearch("Bind", only: .project, limit: 1).results.map(\.hit.id), [project.id])
        XCTAssertEqual(try service.graphSearch("Bind", only: .task, limit: 1).results.map(\.hit.id), [proof.id])
        XCTAssertEqual(try service.graphSearch("Bind", only: .note, limit: 24).results.count, 24)
        let edge = try XCTUnwrap(service.timeline().first { $0.predicate.rawValue == "depends_on" })
        try service.review(edge, as: .forget)
        XCTAssertTrue(try service.graphSearch("Bind", only: .task).results.isEmpty)
        XCTAssertTrue(try service.graphSearch("proofs", only: .task).results.isEmpty)
    }

    func testBusyGenerationAndCancelledTypingDoNotWaitForAnIndexUpdate() async throws {
        let db = try workspace()
        let service = try setup(db)
        try db.save(WorkItem(title: "Draft"))
        try service.synchronize()
        let path = MemoryCatalog.directory(db).appendingPathComponent("index/daymark-v1.lock").path
        let fd = open(path, O_RDONLY)
        defer { close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        let start = Date()
        XCTAssertEqual(try service.graphSearch("Draft").status, .unavailable)
        XCTAssertLessThanOrEqual(Date().timeIntervalSince(start), 2)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try service.graphSearch("Draft")
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled search should not deliver results")
        } catch is CancellationError {}
    }
}
