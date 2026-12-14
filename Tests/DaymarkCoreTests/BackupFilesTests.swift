import XCTest
import CryptoKit
@testable import DaymarkCore

final class BackupFilesTests: XCTestCase {
    private struct PrivateRecord: Record {
        static let kind = "unrecognized-private-kind"
        var id = UUID()
        var body = "Content only available on this Mac"
    }

    private func store() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("시험 # \(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("Workspace.sqlite"))
    }

    private func file(_ name: String, _ db: Database) -> URL {
        db.url.deletingLastPathComponent().appendingPathComponent(name)
    }

    func testBackupTestsReadBackAndRecoversPlaybookWithoutPrivateKinds() throws {
        let db = try store()
        let project = Project(name: "민감한 제목")
        var task = WorkItem(title: "Review the book")
        task.day = TaskCapture.date("2030-07-19")
        task.projectID = project.id
        task.reminder = 10
        task.minute = 480
        let book = Playbook(title: "My personal check", body: "Check the order of {{Pages}}.")
        let privateRow = PrivateRecord()
        try db.save(project)
        try db.storeTask(task)
        try db.save(book)
        try db.save(privateRow)
        let destination = file("Confidential #2.sqlite", db)
        let before = db.version
        let saved = try BackupFiles.save(from: db, to: destination)
        XCTAssertTrue(saved.receiptSaved)
        XCTAssertEqual(db.version, before)
        XCTAssertEqual(saved.report.format, .sqlite)
        XCTAssertEqual(saved.report.recovery?.total, 3)
        XCTAssertEqual(saved.report.recovery?.counts[.playbooks], 1)
        XCTAssertEqual(saved.report.recovery?.unresolved, 0)
        let bytes = try Data(contentsOf: destination)
        XCTAssertEqual(saved.report.digest, SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        let checked = try BackupFiles.verify(destination, workspace: db.url)
        XCTAssertEqual(checked.digest, saved.report.digest)
        XCTAssertEqual(checked.recovery?.total, 3)
        let destinationDB = try store()
        let preview = try BackupFiles.preview(destination, reviewed: checked, in: destinationDB)
        XCTAssertEqual(preview.additions, 3)
        XCTAssertTrue(try destinationDB.all(WorkItem.self).isEmpty)
        try preview.merge()
        XCTAssertEqual(try destinationDB.all(Playbook.self), [book])
        XCTAssertEqual(try destinationDB.all(WorkItem.self).first?.reminder, 10)
        XCTAssertTrue(try destinationDB.all(PrivateRecord.self).isEmpty)
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertEqual(db.version, before)
        let receipt = try BackupStatus(workspace: db.url)
        XCTAssertEqual(receipt.receipt?.count(.other), 1)
        XCTAssertEqual(receipt.receipt?.testedRecords, 3)
        XCTAssertEqual(receipt.changed, [])
        let metadata = BackupReceipt.location(for: db.url)
        let raw = String(decoding: try Data(contentsOf: metadata), as: UTF8.self)
        for secret in [task.id.uuidString, db.url.path, task.title, project.name, book.body,
                       destination.lastPathComponent, PrivateRecord.kind, privateRow.body] {
            XCTAssertFalse(raw.contains(secret))
        }
        for url in [metadata, destination] {
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
            XCTAssertEqual(mode?.intValue, 0o600)
        }
    }

    func testChangesDetectSameCountEditsDeletionsAndRecordsFromSecondConnection() throws {
        let db = try store()
        var note = Note(title: "Compare three drafts")
        let project = Project(name: "Book")
        try db.save(note)
        try db.save(project)
        let original = file("Saved.sqlite", db)
        let first = try BackupFiles.save(from: db, to: original)
        let second = try Database(url: db.url)
        note.body = "Edits from a new session"
        try second.save(note)
        try second.delete(Project.self, id: project.id)
        try second.storeTask(WorkItem(title: "Visit the printer"))
        let changes = try BackupStatus(workspace: db.url)
        XCTAssertEqual(Set(changes.changed), [.notes, .tasks, .projects])
        XCTAssertEqual(changes.count(.notes), 1)
        XCTAssertEqual(changes.count(.projects), 0)
        XCTAssertEqual(changes.receipt?.count(.projects), 1)
        XCTAssertEqual(changes.receipt?.count(.tasks), 0)
        let old = try BackupFiles.verify(original, workspace: db.url)
        XCTAssertEqual(old.digest, first.report.digest)
        XCTAssertEqual(try BackupStatus(workspace: db.url).changed, changes.changed)
        let newer = try BackupFiles.save(from: db, to: file("Second.sqlite", db))
        XCTAssertNotEqual(first.report.digest, newer.report.digest)
        _ = try BackupFiles.verify(original, workspace: db.url)
        XCTAssertEqual(try BackupStatus(workspace: db.url).receipt?.digest, newer.report.digest)
        XCTAssertEqual(try BackupStatus(workspace: db.url).changed, [])
        let independent = try Database(url: file("Private.sqlite", db))
        XCTAssertNil(try BackupStatus(workspace: independent.url).receipt)
    }

    func testJSONCheckCountsMissingLinksWithoutTouchingDestinationOrReceipt() throws {
        let source = try store()
        let destination = try store()
        let project = Project(name: "New edition")
        var task = WorkItem(title: "Review draft")
        task.projectID = project.id
        try source.save(project)
        try source.storeTask(task)
        let url = file("Selected.json", destination)
        try ArchiveIO.workspace(in: source).data(sections: [.tasks]).write(to: url)
        let version = destination.version
        let report = try BackupFiles.verify(url, workspace: destination.url)
        XCTAssertEqual(report.format, .json)
        XCTAssertEqual(report.recovery?.unresolved, 1)
        XCTAssertEqual(report.recovery?.total, 1)
        XCTAssertNil(try BackupStatus(workspace: destination.url).receipt)
        XCTAssertTrue(try destination.all(WorkItem.self).isEmpty)
        let preview = try BackupFiles.preview(url, reviewed: report, in: destination)
        XCTAssertEqual(preview.additions, 1)
        try ArchiveIO.export(.json, from: source).write(to: url, options: .atomic)
        XCTAssertThrowsError(try BackupFiles.preview(url, reviewed: report, in: destination))
        XCTAssertEqual(destination.version, version)
        XCTAssertEqual(try BackupFiles.verify(url, workspace: destination.url).recovery?.unresolved, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("Backups", destination).path))
    }

    func testFailedCheckPreservesPreviousReceiptAndRejectsWorkingFilesAndOverwrites() throws {
        let db = try store()
        let destination = file("First.sqlite", db)
        let prior = try BackupFiles.save(from: db, to: destination)
        XCTAssertEqual(prior.report.recovery?.total, 0)
        let alias = file("Working copy.sqlite", db)
        try FileManager.default.linkItem(at: db.url, to: alias)
        for file in [db.url, alias, BackupReceipt.location(for: db.url), URL(fileURLWithPath: db.url.path + "-wal")] {
            XCTAssertThrowsError(try BackupFiles.verify(file, workspace: db.url))
            XCTAssertThrowsError(try BackupFiles.save(from: db, to: file))
        }
        XCTAssertThrowsError(try BackupFiles.save(from: db, to: destination))
        let invalid = file("Partial.sqlite", db)
        try Data(contentsOf: destination).prefix(130).write(to: invalid)
        XCTAssertThrowsError(try BackupFiles.verify(invalid, workspace: db.url))
        try Data("{}".utf8).write(to: invalid)
        XCTAssertThrowsError(try BackupFiles.verify(invalid, workspace: db.url))
        let oversized = try FileHandle(forWritingTo: invalid)
        try oversized.truncate(atOffset: UInt64(ArchiveIO.maximumBytes + 1))
        try oversized.close()
        XCTAssertThrowsError(try BackupFiles.verify(invalid, workspace: db.url))
        XCTAssertEqual(try BackupStatus(workspace: db.url).receipt?.digest, prior.report.digest)
    }

    func testUnsupportedPortableRecordsLeaveIntactFullCopyAndPriorReceipt() throws {
        let db = try store()
        let prior = try BackupFiles.save(from: db, to: file("Previous.sqlite", db))
        // Simulate old data which fails the current archive’s validation rules.
        try db.save(WorkItem(title: ""))
        let pending = file("New.sqlite", db)
        let saved = try BackupFiles.save(from: db, to: pending)
        XCTAssertFalse(saved.receiptSaved)
        XCTAssertNil(saved.report.recovery)
        XCTAssertNotNil(saved.report.limitation)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
        XCTAssertThrowsError(try BackupFiles.verify(pending, workspace: db.url))
        XCTAssertEqual(try BackupStatus(workspace: db.url).receipt?.digest, prior.report.digest)
        XCTAssertEqual(try BackupStatus(workspace: db.url).changed, [.tasks])
    }

    func testTransferDigestComparisonRejectsPartialOrDifferentInputs() throws {
        let db = try store()
        let saved = try BackupFiles.save(from: db, to: file("Archive.sqlite", db)).report
        let text = saved.digest.uppercased()
        let lines = String(text.prefix(32)) + "\r\n" + String(text.suffix(32))
        XCTAssertEqual(saved.compare(""), .empty)
        XCTAssertEqual(saved.compare("  " + lines + "  "), .match)
        XCTAssertEqual(saved.compare(String(text.dropLast())), .invalid)
        XCTAssertEqual(saved.compare(text + "0"), .invalid)
        XCTAssertEqual(saved.compare(String(repeating: "X", count: 64)), .invalid)
        XCTAssertEqual(saved.compare(String(repeating: "0", count: 64)), .different)
        XCTAssertEqual(saved.compare(text + String(repeating: " ", count: 512)), .invalid)
    }

    func testReceiptCannotFollowASymlinkAndCorruptionCanBeRepaired() throws {
        let db = try store()
        let history = BackupReceipt.location(for: db.url)
        let other = file("Other.txt", db)
        let bytes = Data("Keep this file".utf8)
        try bytes.write(to: other)
        try FileManager.default.createSymbolicLink(at: history, withDestinationURL: other)
        let first = try BackupFiles.save(from: db, to: file("First.sqlite", db))
        XCTAssertFalse(first.receiptSaved)
        XCTAssertEqual(try Data(contentsOf: other), bytes)
        XCTAssertThrowsError(try BackupStatus(workspace: db.url))
        try FileManager.default.removeItem(at: history)
        try Data("Invalid receipt".utf8).write(to: history)
        XCTAssertThrowsError(try BackupStatus(workspace: db.url))
        let next = try BackupFiles.save(from: db, to: file("Second.sqlite", db))
        XCTAssertTrue(next.receiptSaved)
        XCTAssertEqual(try BackupStatus(workspace: db.url).receipt?.digest, next.report.digest)
    }
}
