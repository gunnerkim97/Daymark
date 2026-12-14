import XCTest
@testable import DaymarkCore

private struct CollectionSwitches: Record {
    static let kind = "preferences"
    var id = UUID()
    var disabled: [String]
}

final class MemoryCollectionTests: XCTestCase {
    private let files = FileManager.default

    private struct Fixture {
        let directory: URL
        let root: URL
        let service: MemoryService
        var db: Database { service.database }
        func file(_ name: String) -> URL { root.appendingPathComponent(name, isDirectory: false) }
        func write(_ name: String, _ value: String) throws {
            let url = file(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(value.utf8).write(to: url)
        }
        func reload(_ access: MemoryAccess = .desktop) throws -> MemoryService {
            MemoryService(database: try Database(url: db.url), access: access)
        }
        func newFolder(_ project: UUID? = nil) throws -> MemoryCollection.Plan {
            try service.previewCollection(root, project: project)
        }
        func review(_ project: UUID? = nil) throws -> MemoryCollection.Plan {
            guard let saved = try service.collections(project: project).first else { throw DaymarkError("Missing folder") }
            return try service.previewCollection(root, project: project, refreshing: saved)
        }
        func approve(_ plan: MemoryCollection.Plan) throws {
            try service.applyCollection(plan, selected: Set(plan.rows.filter(\.selectable).map(\.id)))
        }
    }

    private func workspace() throws -> Fixture {
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appendingPathComponent("Field notes", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let service = MemoryService(database: try Database(url: directory.appendingPathComponent("Study.sqlite")))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .documents]
        policy.embedding = .init(provider: .off)
        policy.allowTools = true
        try service.configure(policy)
        return .init(directory: directory, root: root, service: service)
    }

    func testACollectionKeepsItsRecordIdentityAndOnlyAppliesReviewedRows() async throws {
        let f = try workspace()
        let project = Project(name: "Gallery")
        try f.db.save(project)
        try f.write("exhibit/plan.md", "Harbor uses Clay.")
        try f.write("exhibit/saved.md", "Harbor requires Cotton.")
        try f.write("draft/plan.md", "Jade prefers White.")
        try f.write("later.txt", "Deliberately unselected")
        let first = try f.newFolder(project.id)
        XCTAssertEqual(first.rows.count, 4)
        XCTAssertTrue(first.rows.allSatisfy { $0.status == .new })
        XCTAssertTrue(try f.db.all(MemoryFile.self).isEmpty)
        XCTAssertTrue(try f.service.collections().isEmpty)
        let approved = Set(first.rows.filter { $0.relativeName != "later.txt" }.map(\.id))
        let result = try f.service.applyCollection(first, selected: approved)
        XCTAssertEqual(result.added, 3)
        XCTAssertEqual(result.replaced, 0)
        let old = try XCTUnwrap(first.rows.first { $0.relativeName == "exhibit/plan.md" })
        let linked = try XCTUnwrap(f.db.get(MemoryFile.self, id: old.id))
        XCTAssertEqual(linked.projectID, project.id)
        XCTAssertEqual(linked.name, "Field notes/exhibit/plan.md")
        let tool = try f.reload(.tools)
        let brief = try await tool.retrieve(.init("Clay", project: project.id))
        let fact = try XCTUnwrap(brief.facts.first { $0.object.name == "Clay" })
        XCTAssertEqual(fact.evidence.first?.source.id, old.id)
        XCTAssertEqual(fact.evidence.first?.location, "text line 1")

        try f.write("exhibit/plan.md", "Harbor uses Paper.")
        try f.write("tips.md", "Harbor uses Charcoal.")
        try files.removeItem(at: f.file("draft/plan.md"))
        XCTAssertEqual(try f.db.get(MemoryFile.self, id: old.id), linked)
        let reopened = try f.reload()
        let summary = try XCTUnwrap(reopened.collections(project: project.id).first)
        XCTAssertEqual(summary.id, result.collectionID)
        XCTAssertEqual(summary.files, 3)
        XCTAssertEqual(summary.projectName, project.name)
        let plan = try reopened.previewCollection(f.root, project: project.id, refreshing: summary)
        func row(_ path: String) throws -> MemoryCollection.Row {
            try XCTUnwrap(plan.rows.first { $0.relativeName == path })
        }
        let changed = try row("exhibit/plan.md")
        XCTAssertEqual(changed.id, old.id)
        XCTAssertEqual(changed.status, .changed)
        XCTAssertEqual(try row("draft/plan.md").status, .missing)
        XCTAssertEqual(try row("exhibit/saved.md").status, .same)
        XCTAssertEqual(try row("tips.md").status, .new)
        XCTAssertEqual(try row("later.txt").status, .new)
        let diff = try MemoryCollectionDiff(changed)
        XCTAssertEqual(diff.changes.first?.kind, .edited)
        XCTAssertEqual(diff.before.first?.text, "Harbor uses Clay.")
        XCTAssertEqual(diff.after.first?.text, "Harbor uses Paper.")
        let updates = try reopened.applyCollection(plan, selected: [changed.id, row("tips.md").id])
        XCTAssertEqual(updates.collectionID, summary.id)
        XCTAssertEqual(updates.replaced, 1)
        XCTAssertEqual(updates.added, 1)
        XCTAssertEqual(try f.db.all(MemoryFile.self).count, 4)
        XCTAssertEqual(try f.db.get(MemoryFile.self, id: old.id)?.text, "Harbor uses Paper.")
        XCTAssertTrue(try f.db.all(MemoryFile.self).allSatisfy { $0.projectID == project.id })
        XCTAssertThrowsError(try tool.evidence(fact.id, revision: fact.revision, project: project.id))
        XCTAssertFalse(try tool.explain(brief.receipt.id, project: project.id).context.contains("Clay"))
        let fresh = try await tool.retrieve(.init("Paper", project: project.id))
        XCTAssertTrue(fresh.facts.contains { $0.evidence.first?.source.id == changed.id && $0.object.name == "Paper" })
        XCTAssertFalse(files.fileExists(atPath: f.file("draft/plan.md").path))
        XCTAssertEqual(try Data(contentsOf: f.file("exhibit/plan.md")), Data("Harbor uses Paper.".utf8))
    }

    func testWrongFolderSameNameAndDuplicateNewCollectionCannotRetargetExistingCopies() throws {
        let f = try workspace()
        try f.write("same.md", "Same source")
        try f.approve(f.newFolder())
        let saved = try XCTUnwrap(f.service.collections().first)
        let twin = f.directory.appendingPathComponent("Other/Field notes", isDirectory: true)
        try files.createDirectory(at: twin, withIntermediateDirectories: true)
        try Data("Different source".utf8).write(to: twin.appendingPathComponent("same.md"))
        XCTAssertThrowsError(try f.service.previewCollection(twin, refreshing: saved))
        XCTAssertThrowsError(try f.newFolder())
        let collision = try f.service.previewCollection(twin)
        XCTAssertEqual(collision.rows.first?.status, .ambiguous)
        XCTAssertEqual(collision.rows.first?.issue, .occupied)
        let other = Project(name: "Another assignment")
        try f.db.save(other)
        XCTAssertThrowsError(try f.service.previewCollection(f.root, project: other.id, refreshing: saved))
        XCTAssertTrue(try f.service.collections(project: other.id).isEmpty)
        try f.approve(f.service.previewCollection(twin, project: other.id))
        XCTAssertEqual(try f.service.collections().count, 2)
        XCTAssertEqual(try f.service.collections(project: other.id).count, 1)
        XCTAssertThrowsError(try f.review(other.id))
    }

    func testRenameDuplicateTextAndCaseChangesAreNeverGuessed() throws {
        let f = try workspace()
        try f.write("folder/Guide.md", "Original text")
        try f.write("moved.md", "Moved text")
        try f.write("origin.txt", "Matching text")
        try f.approve(f.newFolder())
        try files.moveItem(at: f.file("folder/Guide.md"), to: f.file("folder/tmp.md"))
        try files.moveItem(at: f.file("folder/tmp.md"), to: f.file("folder/guide.md"))
        try files.moveItem(at: f.file("moved.md"), to: f.file("new-name.md"))
        try f.write("copies/a.md", "Duplicate new text")
        try f.write("copies/b.md", "Duplicate new text")
        try f.write("extra.md", "Matching text")
        let plan = try f.review()
        XCTAssertEqual(plan.rows.filter { $0.issue == .name }.count, 2)
        XCTAssertEqual(plan.rows.filter { $0.issue == .duplicate }.count, 2)
        XCTAssertEqual(plan.rows.filter { $0.issue == .saved }.count, 2)
        XCTAssertEqual(plan.rows.filter { $0.status == .missing }.map(\.relativeName), ["moved.md"])
        XCTAssertTrue(plan.rows.allSatisfy { !$0.selectable })
        for row in plan.rows { XCTAssertThrowsError(try f.service.applyCollection(plan, selected: [row.id])) }
        XCTAssertEqual(try f.db.all(MemoryFile.self).count, 3)
        try files.removeItem(at: f.file("copies/b.md"))
        let revised = try f.review()
        XCTAssertEqual(revised.rows.filter(\.selectable).map(\.relativeName), ["copies/a.md"])
    }

    func testByteExactTextComparisonHandlesBOMEndingsAndKoreanNormalization() throws {
        let f = try workspace()
        let composed = "도시에서 첫 전시"
        let decomposed = composed.decomposedStringWithCanonicalMapping
        XCTAssertEqual(composed, decomposed)
        XCTAssertFalse(composed.utf8.elementsEqual(decomposed.utf8))
        try f.write("메모/산책.md", composed)
        try f.write("line.txt", "Keep this\r\n")
        try f.write("source.txt", "\u{feff}Signature")
        try f.approve(f.newFolder())
        try f.write("메모/산책.md", decomposed)
        try f.write("line.txt", "Keep this\n")
        try f.write("source.txt", "Signature")
        let plan = try f.review()
        XCTAssertEqual(plan.rows.map(\.status), [.changed, .changed, .changed])
        let korean = try XCTUnwrap(plan.rows.first { $0.relativeName == "메모/산책.md" })
        let endings = try XCTUnwrap(plan.rows.first { $0.relativeName == "line.txt" })
        let signature = try XCTUnwrap(plan.rows.first { $0.relativeName == "source.txt" })
        XCTAssertEqual(try MemoryCollectionDiff(korean).changes.first?.kind, .edited)
        XCTAssertEqual(try MemoryCollectionDiff(endings).changes.first?.kind, .endings)
        XCTAssertTrue(signature.saved?.hasPrefix("\u{feff}") == true)
        XCTAssertEqual(try MemoryCollectionDiff(signature).changes.first?.kind, .edited)
        try f.approve(plan)
        let fresh = try f.review()
        XCTAssertTrue(fresh.rows.allSatisfy { $0.status == .same })
        XCTAssertTrue(try XCTUnwrap(f.db.get(MemoryFile.self, id: korean.id)).text.utf8.elementsEqual(decomposed.utf8))
    }

    func testOpaqueMetadataBackupAndRestoredRefresh() throws {
        let f = try workspace()
        try f.write("A/blue.md", "Envelope uses Olive.")
        try f.approve(f.newFolder())
        let saved = try XCTUnwrap(f.service.collections().first)
        let row = try XCTUnwrap(f.db.get(MemoryCollectionLink.self, id: saved.id))
        let value = String(decoding: try Database.encoder().encode(row), as: UTF8.self)
        for secret in [f.root.path, f.directory.path, f.directory.lastPathComponent, "Field notes", "blue.md", "Envelope"] {
            XCTAssertFalse(value.contains(secret))
        }
        XCTAssertEqual(BackupCategory(kind: MemoryCollectionLink.kind), .memory)
        XCTAssertNil(BackupCategory.memory.portable)
        let copy = f.directory.appendingPathComponent("Backup.sqlite")
        try f.db.backup(to: copy)
        let backedUp = MemoryService(database: try Database(url: copy))
        let fromBackup = try XCTUnwrap(backedUp.collections().first)
        XCTAssertEqual(saved.id, fromBackup.id)
        try f.write("A/blue.md", "Envelope uses Indigo.")
        let stale = try f.review()
        XCTAssertThrowsError(try backedUp.applyCollection(stale, selected: Set(stale.rows.map(\.id))))
        XCTAssertThrowsError(try backedUp.previewCollection(f.root, refreshing: saved))
        let plan = try backedUp.previewCollection(f.root, refreshing: fromBackup)
        try backedUp.applyCollection(plan, selected: Set(plan.rows.map(\.id)))
        XCTAssertEqual(try backedUp.database.all(MemoryFile.self).first?.text, "Envelope uses Indigo.")
        XCTAssertEqual(try f.db.all(MemoryFile.self).first?.text, "Envelope uses Olive.")
        XCTAssertTrue(try backedUp.timeline().contains { $0.object.name == "Indigo" })
        XCTAssertFalse(try backedUp.timeline().contains { $0.object.name == "Olive" })
    }

    func testSingleImportReplacementAndDeletionDetachCollectionMembership() throws {
        let f = try workspace()
        try f.write("A.md", "Client uses Quartz.")
        try f.write("B.md", "Client requires Slate.")
        try f.write("C.md", "Client builds tests.")
        try f.approve(f.newFolder())
        let rows = try f.db.all(MemoryFile.self)
        let a = try XCTUnwrap(rows.first { $0.name.hasSuffix("/A.md") })
        let b = try XCTUnwrap(rows.first { $0.name.hasSuffix("/B.md") })
        let c = try XCTUnwrap(rows.first { $0.name.hasSuffix("/C.md") })
        let replacement = f.directory.appendingPathComponent("Manual.md")
        try Data("Revised title from manual replacement".utf8).write(to: replacement)
        let request = try MemoryImport(urls: [replacement])
        let updated = try XCTUnwrap(f.service.importDocuments(request, selected: Set(request.items.map(\.id)), replacing: a).first)
        XCTAssertEqual(updated.id, a.id)
        XCTAssertEqual(updated.name, "Manual.md")
        XCTAssertEqual(try f.service.collections().first?.files, 2)
        let neverOverwrite = try XCTUnwrap(f.review().rows.first { $0.relativeName == "A.md" })
        XCTAssertEqual(neverOverwrite.status, .new)
        XCTAssertNotEqual(neverOverwrite.id, a.id)
        try f.service.remove(b)
        XCTAssertEqual(try f.service.collections().first?.files, 1)
        let stored = try XCTUnwrap(f.service.savedCopies(kind: .document).first { $0.key.id == c.id })
        try f.service.deleteSavedCopy(stored)
        XCTAssertTrue(try f.service.collections().isEmpty)
        XCTAssertTrue(try f.db.all(MemoryCollectionLink.self).isEmpty)
        XCTAssertEqual(try f.db.all(MemoryFile.self), [updated])
        XCTAssertTrue(files.fileExists(atPath: f.file("C.md").path))
        try f.service.remove(updated)
        let standalone = try f.service.importDocuments(request, selected: Set(request.items.map(\.id)))
        XCTAssertEqual(standalone.count, 1)
        XCTAssertTrue(try f.db.all(MemoryCollectionLink.self).isEmpty)
    }


    func testAccessBeforeReadAndBeforeCommitAndHiddenRowsNeverEnterAPlan() throws {
        let f = try workspace()
        try f.write("Confidential.md", "MarkerUnseen")
        try f.write("Normal.md", "Current")
        try f.approve(f.newFolder())
        let plan = try f.review()
        let confidential = try XCTUnwrap(plan.rows.first { $0.relativeName == "Confidential.md" })
        let normal = try XCTUnwrap(plan.rows.first { $0.relativeName == "Normal.md" })
        try f.write("Confidential.md", "RevisedUnseen")
        try f.write("Normal.md", "Updated")
        let pending = try f.review()
        let previous = try MemoryPolicy.current(f.db)
        let oldSummary = try XCTUnwrap(f.service.collections().first)
        let blocked = MemorySourceKey(kind: MemoryFile.kind, id: confidential.id)
        try f.service.configure(previous.excluding(blocked))
        XCTAssertThrowsError(try f.service.previewCollection(f.root, refreshing: oldSummary))
        XCTAssertThrowsError(try f.service.validateCollection(pending))
        XCTAssertThrowsError(try f.approve(pending))
        try f.write("other.md", "MarkerUnseen")
        let restricted = try f.review()
        XCTAssertEqual(restricted.rows.map(\.relativeName), ["Normal.md"])
        XCTAssertEqual(try f.service.collections().first?.files, 1)
        XCTAssertThrowsError(try f.service.applyCollection(restricted, selected: [confidential.id]))
        try f.approve(restricted)
        XCTAssertEqual(try f.db.get(MemoryFile.self, id: confidential.id)?.text, "MarkerUnseen")
        XCTAssertFalse(try f.service.sources().contains { $0.key == blocked })
        let exported = String(decoding: try f.service.export(), as: UTF8.self)
        for secret in ["MarkerUnseen", "RevisedUnseen", "Confidential.md"] { XCTAssertFalse(exported.contains(secret)) }
        let current = try MemoryPolicy.current(f.db)
        try f.service.configure(current.excluding(.init(kind: MemoryFile.kind, id: normal.id)))
        XCTAssertTrue(try f.service.collections().isEmpty)
        XCTAssertThrowsError(try f.newFolder())
        XCTAssertTrue(try f.service.sources().isEmpty)
    }

    func testScopedProjectsProviderAndModuleSwitches() throws {
        let f = try workspace()
        let project = Project(name: "Current project")
        try f.db.save(project)
        try f.write("Plan.txt", "Only this project")
        try f.approve(f.newFolder(project.id))
        try f.write("Plan.txt", "New text")
        let summary = try XCTUnwrap(f.service.collections().first)
        let pending = try f.review(project.id)
        let second = try f.reload()
        var switches = CollectionSwitches(disabled: ["projects"])
        try second.database.save(switches)
        XCTAssertTrue(try f.service.collections().isEmpty)
        XCTAssertThrowsError(try f.review(project.id))
        XCTAssertThrowsError(try f.approve(pending))
        switches.disabled = ["memory"]
        try second.database.save(switches)
        XCTAssertThrowsError(try f.service.collections())
        XCTAssertThrowsError(try f.service.previewCollection(f.root))
        XCTAssertThrowsError(try f.approve(pending))
        switches.disabled = []
        try second.database.save(switches)
        XCTAssertThrowsError(try f.approve(pending))
        let active = try MemoryPolicy.current(f.db)
        try f.service.configure(active.excluding(.init(project)))
        XCTAssertThrowsError(try f.service.previewCollection(f.root, project: project.id, refreshing: summary))
        XCTAssertTrue(try f.service.collections().isEmpty)
        var policy = try MemoryPolicy.current(f.db)
        policy.exclusions = []
        policy.providers.remove(.documents)
        try f.service.configure(policy)
        XCTAssertThrowsError(try f.service.collections())
        XCTAssertThrowsError(try f.service.previewCollection(f.root, project: project.id))
        XCTAssertEqual(try f.db.all(MemoryFile.self).first?.text, "Only this project")
    }

    func testToolsAndAssistantsCannotInspectApplyOrBrowseFolders() throws {
        let f = try workspace()
        try f.write("Example.swift", "import SwiftUI")
        let plan = try f.newFolder()
        for role in [MemoryAccess.tools, .assistant] {
            let denied = try f.reload(role)
            XCTAssertThrowsError(try denied.previewCollection(f.root))
            XCTAssertThrowsError(try denied.collections())
            XCTAssertThrowsError(try denied.validateCollection(plan))
            XCTAssertThrowsError(try denied.applyCollection(plan, selected: Set(plan.rows.map(\.id))))
        }
        XCTAssertTrue(try f.db.all(MemoryFile.self).isEmpty)
    }

    func testAtomicApplicationAndNoImplicitSelection() throws {
        let f = try workspace()
        try f.write("first.md", "One version")
        try f.write("second.md", "Two versions")
        let plan = try f.newFolder()
        let ids = Set(plan.rows.map(\.id))
        XCTAssertThrowsError(try f.service.applyCollection(plan, selected: []))
        XCTAssertThrowsError(try f.service.applyCollection(plan, selected: ids.union([UUID()])))
        // Exercise a failure on the last write after both documents were saved.
        try f.db.memorySchema("""
            CREATE TEMP TRIGGER reject_folder BEFORE INSERT ON records
            WHEN NEW.kind='memoryCollection'
            BEGIN SELECT RAISE(ABORT,'injected folder failure'); END;
            """)
        XCTAssertThrowsError(try f.approve(plan))
        XCTAssertTrue(try f.db.all(MemoryFile.self).isEmpty)
        XCTAssertTrue(try f.db.all(MemoryCollectionLink.self).isEmpty)
        try f.db.memorySchema("DROP TRIGGER reject_folder")
        try f.approve(plan)
        XCTAssertEqual(try f.db.all(MemoryFile.self).count, 2)
        XCTAssertThrowsError(try f.approve(plan))
        XCTAssertEqual(try f.service.collections().count, 1)
    }

    func testRewritesAndUnselectedChangesInvalidateAPreviewButUnrelatedTasksDoNot() throws {
        let f = try workspace()
        try f.write("a.txt", "Old A")
        try f.write("b.txt", "Old B")
        try f.approve(f.newFolder())
        try f.write("a.txt", "New A")
        try f.write("b.txt", "New B")
        let stale = try f.review()
        let rows = try f.db.all(MemoryFile.self)
        let other = try f.reload()
        try other.database.save(XCTUnwrap(rows.first { $0.name.hasSuffix("b.txt") }))
        let a = try XCTUnwrap(rows.first { $0.name.hasSuffix("a.txt") })
        XCTAssertThrowsError(try f.service.applyCollection(stale, selected: [a.id]))
        XCTAssertEqual(try f.db.get(MemoryFile.self, id: a.id)?.text, "Old A")
        let filesChanged = try f.review()
        try f.write("b.txt", "Third version")
        XCTAssertThrowsError(try f.service.applyCollection(filesChanged, selected: [a.id]))
        let fresh = try f.review()
        try other.database.save(WorkItem(title: "Independent task"))
        try f.service.applyCollection(fresh, selected: [a.id])
        XCTAssertEqual(try f.db.get(MemoryFile.self, id: a.id)?.text, "New A")
        let now = try f.review()
        let metadata = try XCTUnwrap(other.database.all(MemoryCollectionLink.self).first)
        try other.database.save(metadata)
        XCTAssertThrowsError(try f.approve(now))
        XCTAssertEqual(try f.db.all(MemoryFile.self).first { $0.name.hasSuffix("b.txt") }?.text, "Old B")
    }


    func testAnyInPlaceMemberEditInvalidatesTheApproval() throws {
        let f = try workspace()
        try f.write("one.md", "Original")
        try f.write("two.md", "Second")
        try f.approve(f.newFolder())
        try f.write("one.md", "Approved change")
        let review = try f.review()
        let other = try f.reload()
        let first = try XCTUnwrap(review.rows.first { $0.relativeName == "one.md" })
        let second = try XCTUnwrap(review.rows.first { $0.relativeName == "two.md" })
        // Normal clients use Database.save. Exercise an in-place edit where
        // count and maximum sequence nevertheless remain unchanged.
        try other.database.memoryQuery(
            "UPDATE records SET json=json_set(json,'$.text',?) WHERE kind=? AND id=?",
            ["Edited", MemoryFile.kind, second.id.uuidString])
        XCTAssertThrowsError(try f.service.validateCollection(review))
        XCTAssertThrowsError(try f.service.applyCollection(review, selected: [first.id]))
        XCTAssertEqual(try f.db.get(MemoryFile.self, id: first.id)?.text, "Original")
        XCTAssertEqual(try f.db.get(MemoryFile.self, id: second.id)?.text, "Edited")
    }

    func testLeadingMarksAndOversizedFilesCannotBeMistakenForReadablePaths() throws {
        let f = try workspace()
        try f.write("kept.md", "Available")
        try f.write("later.md", "Earlier")
        try f.approve(f.newFolder())
        try f.write("\u{0301}name.md", "Leading mark")
        try f.write(".\u{0307}hidden.md", "Hidden")
        try f.write("later.md", String(repeating: "a", count: 2_000_001))
        let plan = try f.review()
        XCTAssertTrue(plan.limited)
        XCTAssertTrue(plan.incomplete)
        XCTAssertEqual(plan.rows.count, 2)
        XCTAssertEqual(plan.rows.first { $0.relativeName == "later.md" }?.status, .unchecked)
        XCTAssertEqual(plan.rows.first { $0.relativeName == "kept.md" }?.status, .same)
        XCTAssertFalse(plan.rows.contains { $0.selectable })
        try f.write("later.md", "Short enough")
        let fresh = try f.review()
        XCTAssertFalse(fresh.incomplete)
        XCTAssertEqual(fresh.rows.first { $0.relativeName == "later.md" }?.status, .changed)
    }

    func testNoLinksHiddenFilesCredentialsOrPrivateDirectories() throws {
        let f = try workspace()
        try f.write("kept.txt", "OK")
        try f.write(".dot.md", "Hidden")
        try f.write("private/Field.md", "Contents")
        try f.write("secrets/Field.md", "Contents")
        try f.write("Folder.app/Text.md", "Bundle")
        try f.write("node_modules/Layout.md", "Node")
        try f.write("guide.md", "Hello\nAPI_KEY = masked")
        try f.write("example.md", "{\n\"password\": \"pretend\"\n}")
        try f.write("file\u{202e}d.md", "Hidden direction")
        try f.write("contents.md", "Hidden\u{2067} direction")
        try f.write("strange\nname.md", "Newline")
        try f.write("style.min.css", "Hidden")
        try f.write("file..md", "\0")
        try Data([0x56, 0xfe]).write(to: f.file("Invalid.md"))
        try Data("External".utf8).write(to: f.directory.appendingPathComponent("External.txt"))
        try files.createSymbolicLink(at: f.file("Alias.txt"), withDestinationURL: f.directory.appendingPathComponent("External.txt"))
        try files.createSymbolicLink(at: f.file("directory"), withDestinationURL: f.directory)
        try files.linkItem(at: f.directory.appendingPathComponent("External.txt"), to: f.file("HardLink.md"))
        let result = try f.newFolder()
        XCTAssertEqual(result.rows.map(\.relativeName), ["kept.txt"])
        XCTAssertGreaterThan(result.skipped, 10)
        let through = f.directory.appendingPathComponent("through", isDirectory: true)
        try files.createSymbolicLink(at: through, withDestinationURL: f.directory)
        XCTAssertThrowsError(try f.service.previewCollection(through.appendingPathComponent("Field notes", isDirectory: true)))
        let root = f.directory.appendingPathComponent("Link", isDirectory: true)
        try files.createSymbolicLink(at: root, withDestinationURL: f.root)
        XCTAssertThrowsError(try f.service.previewCollection(root))
        let traversal = URL(string: f.root.absoluteString + "../Field%20notes/")!
        XCTAssertThrowsError(try f.service.previewCollection(traversal))
        let encoded = URL(string: f.root.absoluteString + "%2e%2e/Field%20notes/")!
        XCTAssertThrowsError(try f.service.previewCollection(encoded))
        XCTAssertThrowsError(try f.service.previewCollection(URL(string: "https://example.invalid/")!))
        XCTAssertThrowsError(try f.service.previewCollection(URL(string: "file://server.invalid/documents/")!))
        try f.approve(result)
        try f.write("kept.txt", "password: hidden")
        let hidden = try f.review()
        XCTAssertEqual(hidden.rows.first?.status, .unchecked)
        XCTAssertNil(hidden.rows.first?.incoming)
    }

    func testSymlinkSwapAndSameTextReplacementDuringReviewRejectTheEntireBatch() throws {
        let f = try workspace()
        try f.write("plans/alpha.md", "Expected")
        try f.write("b.md", "One ordinary file")
        let plan = try f.newFolder()
        let before = f.directory.appendingPathComponent("archive", isDirectory: true)
        try files.moveItem(at: f.file("plans"), to: before)
        try files.createSymbolicLink(at: f.file("plans"), withDestinationURL: before)
        XCTAssertThrowsError(try f.approve(plan))
        XCTAssertTrue(try f.db.all(MemoryFile.self).isEmpty)
        try files.removeItem(at: f.file("plans"))
        try files.moveItem(at: before, to: f.file("plans"))
        let other = try f.newFolder()
        try Data("Expected".utf8).write(to: f.file("plans/alpha.md"), options: .atomic)
        XCTAssertThrowsError(try f.approve(other))
        XCTAssertTrue(try f.db.all(MemoryFile.self).isEmpty)
    }

    func testFolderLimitsDistinguishIncompleteFromMissingAndAllowAnotherReview() throws {
        let f = try workspace()
        try f.write("z-last.md", "Inspect last")
        try f.approve(f.newFolder())
        for index in 0..<121 { try f.write("a-\(index).md", "One value \(index)") }
        let page = try f.review()
        XCTAssertTrue(page.incomplete)
        XCTAssertTrue(page.limited)
        XCTAssertEqual(page.rows.filter(\.selectable).count, MemoryImport.fileLimit)
        XCTAssertEqual(page.rows.filter { $0.status == .unchecked }.map(\.relativeName), ["z-last.md"])
        XCTAssertFalse(page.rows.contains { $0.status == .missing })
        XCTAssertThrowsError(try f.approve(page))
        let first = try XCTUnwrap(page.rows.first)
        try f.service.applyCollection(page, selected: [first.id])
        XCTAssertEqual(try f.db.all(MemoryFile.self).count, 2)
        for index in 0..<105 { try files.removeItem(at: f.file("a-\(index).md")) }
        let next = try f.review()
        XCTAssertFalse(next.incomplete)
        XCTAssertEqual(next.rows.first { $0.relativeName == "z-last.md" }?.status, .same)
        XCTAssertEqual(next.rows.first { $0.relativeName == first.relativeName }?.status, .missing)
        XCTAssertGreaterThan(next.rows.filter(\.selectable).count, 0)
    }

    func testUnreadableTextStillConsumesTheFolderBudgetAndDepthIsBounded() throws {
        let f = try workspace()
        try f.write("z.md", "Reviewed")
        try f.approve(f.newFolder())
        let binary = Data(repeating: 0, count: 2_000_000)
        for index in 0..<3 { try binary.write(to: f.file("binary-\(index).md")) }
        let full = try f.review()
        XCTAssertTrue(full.limited)
        XCTAssertEqual(full.rows.map(\.status), [.unchecked])
        XCTAssertTrue(full.rows.allSatisfy { $0.incoming == nil })
        for index in 0..<3 { try files.removeItem(at: f.file("binary-\(index).md")) }
        let path = String(repeating: "folder/", count: 16)
        try f.write(path + "deep.md", "Too deep")
        let deep = try f.review()
        XCTAssertTrue(deep.limited)
        XCTAssertEqual(deep.rows.map(\.status), [.same])
        try files.removeItem(at: f.file("folder"))
        XCTAssertFalse(try f.review().incomplete)
    }

    func testMovingTheOriginalDirectoryKeepsIdentityButARenameNeedsTheSavedSpelling() throws {
        let f = try workspace()
        try f.write("file.md", "Original")
        try f.approve(f.newFolder())
        let summary = try XCTUnwrap(f.service.collections().first)
        let movedParent = f.directory.appendingPathComponent("Different parent", isDirectory: true)
        let moved = movedParent.appendingPathComponent(f.root.lastPathComponent, isDirectory: true)
        try files.createDirectory(at: movedParent, withIntermediateDirectories: true)
        try files.moveItem(at: f.root, to: moved)
        let afterMove = try f.service.previewCollection(moved, refreshing: summary)
        XCTAssertEqual(afterMove.rows.map(\.status), [.same])
        let renamed = movedParent.appendingPathComponent("Renamed", isDirectory: true)
        try files.moveItem(at: moved, to: renamed)
        XCTAssertThrowsError(try f.service.previewCollection(renamed, refreshing: summary))
        XCTAssertThrowsError(try f.service.previewCollection(renamed))
        try files.moveItem(at: renamed, to: f.root)
        XCTAssertEqual(try f.review().rows.map(\.status), [.same])
    }

    func testCancelledScansAndApplicationsLeaveNoWorkspaceCopies() async throws {
        let f = try workspace()
        try f.write("file.md", "Reviewed")
        let plan = try f.newFolder()
        let root = f.root
        let memory = f.service
        for saving in [false, true] {
            let cancelled = try await Task.detached {
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    if saving {
                        try memory.applyCollection(plan, selected: Set(plan.rows.map(\.id)))
                    } else {
                        _ = try memory.previewCollection(root)
                    }
                    return false
                } catch is CancellationError {
                    return true
                }
            }.value
            XCTAssertTrue(cancelled)
            XCTAssertTrue(try f.db.all(MemoryFile.self).isEmpty)
            XCTAssertTrue(try f.db.all(MemoryCollectionLink.self).isEmpty)
        }
        try f.approve(plan)
        XCTAssertEqual(try f.service.collections().first?.files, 1)
    }

    func testDiffLimitRetainsBothEntireCopies() throws {
        let f = try workspace()
        let original = String(repeating: "Line\n", count: WatchLine.lineLimit + 1)
        try f.write("long.md", original)
        try f.approve(f.newFolder())
        try f.write("long.md", original + "Last")
        let row = try XCTUnwrap(f.review().rows.first)
        XCTAssertThrowsError(try MemoryCollectionDiff(row))
        XCTAssertEqual(row.status, .changed)
        XCTAssertEqual(row.saved, original)
        XCTAssertEqual(row.incoming, original + "Last")
    }


    func testLateFolderEditFailsMetadataVerificationInsideWriter() throws {
        let f = try workspace()
        try f.write("nested/plan.md", "Reviewed")
        let walk = try MemoryFolderWalk(url: f.root)
        let stamps = Set(walk.files.map(\.stamp))
        try walk.checkBeforeCommit(stamps)
        XCTAssertThrowsError(try f.db.transaction {
            try f.db.save(MemoryFile(name: "Would be saved.md", text: "temporary"))
            try f.write("nested/plan.md", "Changed between verified read and commit")
            try walk.checkBeforeCommit(stamps)
        })
        XCTAssertTrue(try f.db.all(MemoryFile.self).isEmpty)
        XCTAssertEqual(try String(contentsOf: f.file("nested/plan.md"), encoding: .utf8), "Changed between verified read and commit")
    }

    func testTwoIndependentConnectionsCannotCommitTheSameReviewedFolder() async throws {
        let f = try workspace()
        try f.write("guide.md", "Guide one")
        try f.write("notes.md", "Notes one")
        try f.approve(f.newFolder())
        let workerA = try f.reload(), workerB = try f.reload()
        for round in 1...4 {
            try f.write("guide.md", "Guide version \(round)")
            try f.write("notes.md", "Notes version \(round)")
            let plan = try f.review()
            let g = try XCTUnwrap(plan.rows.first { $0.relativeName == "guide.md" })
            let n = try XCTUnwrap(plan.rows.first { $0.relativeName == "notes.md" })
            let winners = await withTaskGroup(of: UUID?.self) { group in
                for (service, row) in [(workerA, g), (workerB, n)] {
                    group.addTask {
                        do {
                            try service.applyCollection(plan, selected: [row.id])
                            return row.id
                        } catch { return nil }
                    }
                }
                var ids = [UUID]()
                for await id in group { if let id { ids.append(id) } }
                return ids
            }
            XCTAssertEqual(winners.count, 1)
            let changes = try f.review().rows.filter(\.selectable)
            XCTAssertEqual(changes.count, 1)
            XCTAssertNotEqual(changes.first?.id, winners.first)
        }
    }

    func testSameNameSeparateOriginsAndPaginationStayIndependent() throws {
        let f = try workspace()
        try f.write("one.md", "The first folder")
        try f.approve(f.newFolder())
        let other = f.directory.appendingPathComponent("Other/Field notes", isDirectory: true)
        try files.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("The second folder".utf8).write(to: other.appendingPathComponent("two.md"))
        try f.approve(f.service.previewCollection(other))
        let first = try XCTUnwrap(f.service.collections(limit: 1).first)
        let next = try XCTUnwrap(f.service.collections(limit: 1, offset: 1).first)
        XCTAssertEqual(first.name, next.name)
        XCTAssertNotEqual(first.id, next.id)
        XCTAssertEqual(first.sample, "two.md")
        XCTAssertEqual(next.sample, "one.md")
        XCTAssertTrue(try f.service.collections(limit: 1, offset: 2).isEmpty)
        XCTAssertThrowsError(try f.service.previewCollection(f.root, refreshing: first))
        XCTAssertThrowsError(try f.service.previewCollection(other, refreshing: next))
    }


    func testSavedEvidenceComparisonChecksLiteralQuotesProjectAndPermissions() throws {
        let f = try workspace()
        let project = Project(name: "Assigned")
        try f.db.save(project)
        try f.write("Brief.md", "Arrow uses Clay.\nArrow prefers Cotton.")
        try f.write("Reference.md", "Reference uses Graphite.")
        try f.approve(f.newFolder(project.id))
        try f.write("Brief.md", "A new opening\r\nArrow uses Poplar.\u{2028}Arrow prefers Cotton.\nArrow prefers Cotton.")
        try f.write("Third.md", "Third uses Casein.")
        try files.removeItem(at: f.file("Reference.md"))
        let plan = try f.review(project.id)
        let changed = try XCTUnwrap(plan.rows.first { $0.status == .changed })
        let fresh = try XCTUnwrap(plan.rows.first { $0.status == .new })
        let missing = try XCTUnwrap(plan.rows.first { $0.status == .missing })
        let result = try f.service.collectionEvidence(plan, file: changed.id)
        let absent = try XCTUnwrap(result.items.first { $0.quote == "Arrow uses Clay." })
        XCTAssertEqual(absent.location, "text line 1")
        XCTAssertEqual(absent.match, .absent)
        XCTAssertNil(absent.firstLine)
        XCTAssertEqual(absent.trust, .inference)
        let retained = try XCTUnwrap(result.items.first { $0.quote == "Arrow prefers Cotton." })
        XCTAssertEqual(retained.location, "text line 2")
        XCTAssertEqual(retained.match, .present)
        XCTAssertEqual(retained.firstLine, 3)
        XCTAssertTrue(result.items.allSatisfy { $0.quote?.contains("Poplar") != true })
        let page = try f.service.collectionEvidence(plan, file: changed.id, limit: 1, offset: 1)
        XCTAssertEqual(page.items.first?.id, result.items[1].id)
        let stored = try f.service.collectionEvidence(plan, file: missing.id)
        XCTAssertTrue(stored.items.allSatisfy { $0.match == .stored })
        XCTAssertThrowsError(try f.service.collectionEvidence(plan, file: fresh.id))
        XCTAssertThrowsError(try f.reload(.tools).collectionEvidence(plan, file: changed.id))
        XCTAssertTrue(try f.service.receipts().isEmpty)
        let exported = String(decoding: try f.service.export(project: project.id), as: UTF8.self)
        XCTAssertFalse(exported.contains("Poplar"))
        XCTAssertFalse(exported.contains("Casein"))
        let current = try MemoryPolicy.current(f.db)
        try f.service.configure(current.excluding(.init(kind: MemoryFile.kind, id: changed.id)))
        XCTAssertThrowsError(try f.service.collectionEvidence(plan, file: changed.id))
        XCTAssertTrue(try f.service.collections().allSatisfy { $0.sample != changed.relativeName })
    }

    func testUnchangedAndEditedFilesNeverLoseSensitiveScreening() throws {
        let f = try workspace()
        try f.write("title.md", "Label uses Amber.")
        try f.write("entry.md", "Entry uses Ochre.")
        try f.approve(f.newFolder())
        let first = try f.review()
        let pending = try XCTUnwrap(first.rows.first { $0.relativeName == "entry.md" })
        var original = try XCTUnwrap(f.db.get(MemoryFile.self, id: pending.id))
        original.text = "Keep confidential\napi_key=synthetic"
        try f.db.save(original)
        XCTAssertThrowsError(try f.service.collectionEvidence(first, file: pending.id))
        XCTAssertEqual(try f.service.collections().first?.files, 1)
        let visible = try f.review()
        XCTAssertEqual(visible.rows.map(\.relativeName), ["title.md"])
        try f.write("title.md", "Safe update")
        let plan = try f.review()
        try f.write("title.md", "password=synthetic")
        XCTAssertThrowsError(try f.approve(plan))
        XCTAssertEqual(try f.db.all(MemoryFile.self).first { $0.name.hasSuffix("title.md") }?.text, "Label uses Amber.")
    }

}
