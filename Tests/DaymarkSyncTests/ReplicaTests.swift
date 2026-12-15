import Foundation
import SQLite3
import XCTest
@testable import DaymarkSync

private enum ReplicaFailure: Error { case fixture, validation, didNotConverge }

/// A separate writer using Database.swift's schema and replacement semantics.
/// No in-memory notifications are involved in discovery of local edits.
private final class ReplicaPeer {
    let url: URL
    let id: UUID
    let writer: OpaquePointer
    var scope: Set<String> = ["task", "project", "note", "habit"]
    var replica: SyncReplica!
    var rejected: UUID?

    init(_ url: URL, id: UUID = UUID()) throws {
        self.url = url
        self.id = id
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { throw ReplicaFailure.fixture }
        writer = db
        try exec("""
            PRAGMA journal_mode=WAL;
            PRAGMA trusted_schema=OFF;
            CREATE TABLE IF NOT EXISTS records(
              seq INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT NOT NULL,id TEXT NOT NULL,json TEXT NOT NULL,
              UNIQUE(kind,id));
            """)
        try reopen()
    }

    deinit { sqlite3_close(writer) }

    func reopen(_ enabled: Set<String>? = nil) throws {
        if let enabled { scope = enabled }
        replica = try SyncReplica(databaseURL: url, deviceID: id, kinds: scope) { [rejected] kind, id, data in
            let body = try JSONDecoder().decode([String: String].self, from: data)
            guard id != rejected, body["id"] == id.uuidString, body["title"] != nil else {
                throw ReplicaFailure.validation
            }
        }
    }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK else { throw ReplicaFailure.fixture }
    }

    func query(_ sql: String) throws -> String? {
        var result: OpaquePointer?
        guard sqlite3_prepare_v2(writer, sql, -1, &result, nil) == SQLITE_OK, let result else { throw ReplicaFailure.fixture }
        defer { sqlite3_finalize(result) }
        switch sqlite3_step(result) {
        case SQLITE_ROW: return String(cString: sqlite3_column_text(result, 0))
        case SQLITE_DONE: return nil
        default: throw ReplicaFailure.fixture
        }
    }

    func save(_ id: UUID, _ title: String?, kind: String = "task") throws {
        if let title {
            let data = try JSONEncoder().encode(["id": id.uuidString, "title": title])
            let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "'", with: "''")
            try exec("INSERT OR REPLACE INTO records(kind,id,json) VALUES('\(kind)','\(id.uuidString)','\(json)')")
        } else {
            try exec("DELETE FROM records WHERE kind='\(kind)' AND id='\(id.uuidString)'")
        }
    }

    func title(_ id: UUID, kind: String = "task") throws -> String? {
        guard let raw = try query("SELECT json FROM records WHERE kind='\(kind)' AND id='\(id.uuidString)'") else { return nil }
        return try Self.title(Data(raw.utf8))
    }

    static func title(_ data: Data?) throws -> String? {
        guard let data else { return nil }
        return try JSONDecoder().decode([String: String].self, from: data)["title"]
    }

    func next(_ target: ReplicaPeer) throws -> Data? {
        try replica.nextFrame(for: target.id, kinds: scope.intersection(target.scope))
    }

    @discardableResult
    func deliver(_ frame: Data, to target: ReplicaPeer, ack: Bool = true) throws -> SyncReceipt {
        XCTAssertLessThanOrEqual(frame.count, 528_384)
        let kinds = scope.intersection(target.scope)
        let result = try target.replica.receive(frame, from: id, kinds: kinds)
        let reply = try XCTUnwrap(result.acknowledgment)
        if ack {
            let answer = try replica.receive(reply, from: target.id, kinds: kinds)
            XCTAssertNil(answer.acknowledgment)
        }
        return result
    }

    func pump(_ other: ReplicaPeer) throws {
        for _ in 0..<200 {
            var done = true
            if let data = try next(other) { done = false; try deliver(data, to: other) }
            if let data = try other.next(self) { done = false; try other.deliver(data, to: self) }
            if done { return }
        }
        throw ReplicaFailure.didNotConverge
    }
}

final class ReplicaTests: XCTestCase {
    private func peer(id: UUID = UUID()) throws -> ReplicaPeer {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return try ReplicaPeer(folder.appendingPathComponent("Fixture.sqlite"), id: id)
    }

    func testSQLiteChangeCaptureTracksRollbackAndAllExternalWriters() throws {
        let a = try peer(), b = try peer(), key = UUID()
        try a.exec("BEGIN IMMEDIATE")
        try a.save(key, "Rolled back")
        try a.exec("ROLLBACK")
        XCTAssertNil(try a.next(b))
        for kind in a.scope {
            try a.save(key, "Temporary", kind: kind)
            try a.save(key, "한글 \(kind)", kind: kind)
        }
        try a.pump(b)
        for kind in a.scope { XCTAssertEqual(try b.title(key, kind: kind), "한글 \(kind)") }
        let seq = try b.query("SELECT seq FROM records WHERE kind='task'")
        try a.save(key, "Today’s work")
        try a.pump(b)
        XCTAssertNotEqual(try b.query("SELECT seq FROM records WHERE kind='task'"), seq)
        XCTAssertEqual(try b.title(key), "Today’s work")
        try a.exec("UPDATE records SET json='{\"id\":\"\(key.uuidString)\",\"title\":\"Changed in place\"}' WHERE kind='task'")
        try a.pump(b)
        XCTAssertEqual(try b.title(key), "Changed in place")
        try a.save(key, nil)
        try a.reopen()
        try a.pump(b)
        XCTAssertNil(try b.title(key))
        XCTAssertEqual(try b.title(key, kind: "note"), "한글 note")
        try b.reopen()
        XCTAssertNil(try b.next(a))
        XCTAssertNil(try a.next(b))
    }

    func testScopesExcludePrivateRowsAndReconcileWhilePaused() throws {
        let a = try peer(), b = try peer(), key = UUID()
        for kind in ["agentRun", "diaryDraft", "diaryEntry", "preference", "memoryPolicy", "secret"] {
            try a.save(key, "local", kind: kind)
        }
        XCTAssertNil(try a.next(b))
        XCTAssertEqual(try a.query("SELECT COUNT(*) FROM sync_dirty"), "0")
        XCTAssertThrowsError(try SyncReplica(databaseURL: a.url, deviceID: a.id, kinds: ["diaryDraft"]) { _, _, _ in })
        try a.reopen(a.scope.union(["diaryEntry"]))
        XCTAssertNil(try a.next(b))
        XCTAssertThrowsError(try b.replica.nextFrame(for: a.id, kinds: a.scope))
        try b.reopen(a.scope)
        let data = try XCTUnwrap(a.next(b))
        XCTAssertThrowsError(try b.replica.receive(data, from: a.id, kinds: ["task"]))
        XCTAssertNil(try b.title(key, kind: "diaryEntry"))
        try a.pump(b)
        XCTAssertEqual(try b.title(key, kind: "diaryEntry"), "local")
        XCTAssertEqual(try b.query("SELECT COUNT(*) FROM records"), "1")
        try SyncReplica.pauseTracking(databaseURL: a.url)
        try a.save(key, nil, kind: "diaryEntry")
        try a.save(key, "After pause")
        XCTAssertEqual(try a.query("SELECT COUNT(*) FROM sync_dirty"), "0")
        XCTAssertThrowsError(try a.next(b))
        try a.reopen(["task"])
        try a.pump(b)
        XCTAssertEqual(try b.title(key, kind: "diaryEntry"), "local")
        XCTAssertEqual(try b.title(key), "After pause")
        try a.reopen(b.scope)
        try a.pump(b)
        XCTAssertNil(try b.title(key, kind: "diaryEntry"))
    }

    func testLostAcknowledgmentReconnectNewPeerAndReorderedOldFrames() throws {
        let a = try peer(), b = try peer(), c = try peer(), key = UUID()
        try a.save(key, "First")
        let first = try XCTUnwrap(a.next(b))
        try a.deliver(first, to: b, ack: false)
        XCTAssertEqual(try a.next(b), first)
        XCTAssertEqual(try a.deliver(first, to: b).changedRecords, 0)
        try a.save(key, "Second")
        let pending = try XCTUnwrap(a.next(b))
        try a.deliver(first, to: b)
        XCTAssertEqual(try a.next(b), pending)
        try a.deliver(pending, to: b)
        try a.save(key, nil)
        try a.pump(b)
        try b.pump(c)
        try a.deliver(first, to: b)
        try a.deliver(pending, to: b)
        XCTAssertNil(try b.title(key))
        XCTAssertNil(try c.title(key))
        XCTAssertEqual(try b.replica.conflicts().count, 0)
        try c.save(key, "Restored")
        try c.pump(a)
        try a.pump(b)
        XCTAssertEqual(try b.title(key), "Restored")
        try a.replica.forget(peer: b.id)
        XCTAssertNotNil(try a.next(b))
        try a.pump(b)
        XCTAssertNil(try a.next(b))
        XCTAssertThrowsError(try c.replica.receive(first, from: a.id, kinds: a.scope))
        XCTAssertThrowsError(try b.replica.receive(first, from: c.id, kinds: a.scope))
    }

    func testThreeOfflineEditsAndExplicitConflictRecovery() throws {
        let a = try peer(), b = try peer(), c = try peer(), key = UUID()
        try a.save(key, "First")
        try a.pump(b)
        try b.pump(c)
        try a.save(key, "One")
        try b.save(key, "Two")
        try c.save(key, "Three")
        try c.pump(a)
        try a.pump(b)
        try b.pump(c)
        try c.pump(a)
        let winner = try XCTUnwrap(a.title(key))
        let expected = Set(["One","Two","Three"])
        for p in [a,b,c] {
            try p.reopen()
            XCTAssertEqual(try p.title(key), winner)
            let conflicts = try p.replica.conflicts()
            XCTAssertEqual(conflicts.count, 2)
            let other = try conflicts.compactMap { try ReplicaPeer.title($0.alternate) }
            XCTAssertEqual(Set(other + [winner]), expected)
        }
        let conflict = try XCTUnwrap(b.replica.conflicts().first)
        let replacement = try ReplicaPeer.title(conflict.alternate)
        try b.replica.resolve(conflict, useAlternate: true)
        XCTAssertEqual(try b.title(key), replacement)
        XCTAssertEqual(try b.replica.conflicts().count, 1)
        try b.replica.resolve(try XCTUnwrap(b.replica.conflicts().first), useAlternate: false)
        try b.pump(c)
        try c.pump(a)
        try b.pump(a)
        for p in [a,b,c] {
            XCTAssertEqual(try p.title(key), replacement)
            XCTAssertTrue(try p.replica.conflicts().isEmpty)
        }
        XCTAssertNil(try a.next(b))
        XCTAssertNil(try b.next(c))
    }

    func testConcurrentDeletionStaleResolutionAndEditPreserveTheAlternate() throws {
        let a = try peer(), b = try peer(), key = UUID()
        try a.save(key, "Original")
        try a.pump(b)
        try a.save(key, nil)
        try b.save(key, "New text")
        try a.pump(b)
        XCTAssertNil(try a.title(key))
        let old = try XCTUnwrap(b.replica.conflicts().first)
        XCTAssertNil(old.current)
        XCTAssertEqual(try ReplicaPeer.title(old.alternate), "New text")
        try b.save(key, "Replacement")
        XCTAssertThrowsError(try b.replica.resolve(old, useAlternate: true))
        let new = try XCTUnwrap(b.replica.conflicts().first)
        XCTAssertEqual(try ReplicaPeer.title(new.current), "Replacement")
        XCTAssertEqual(try ReplicaPeer.title(new.alternate), "New text")
        try b.replica.resolve(new, useAlternate: true)
        try a.pump(b)
        XCTAssertEqual(try a.title(key), "New text")
        XCTAssertEqual(try b.title(key), "New text")
        XCTAssertTrue(try a.replica.conflicts().isEmpty)
    }

    func testMultiChunkNoPartialWritesAndRelaunchBetweenChunks() throws {
        let a = try peer(), b = try peer(), key = UUID()
        let value = String(repeating: "서울 2026 ", count: 120_000)
        try a.save(key, value, kind: "note")
        let start = try XCTUnwrap(a.next(b))
        let middle = try a.deliver(start, to: b)
        XCTAssertEqual(middle.changedRecords, 0)
        XCTAssertNil(try b.title(key, kind: "note"))
        try b.reopen()
        try a.deliver(try XCTUnwrap(a.next(b)), to: b)
        XCTAssertEqual(try a.next(b), start)
        try a.deliver(start, to: b)
        let partial = try XCTUnwrap(a.next(b))
        try a.deliver(partial, to: b, ack: false)
        XCTAssertNil(try b.title(key, kind: "note"))
        a.replica.disconnected(b.id)
        try a.pump(b)
        let received = try b.title(key, kind: "note")
        XCTAssertTrue(received == value)
        XCTAssertNil(try a.next(b))
    }

    func testBatchValidationFailureRollsBackAndRetries() throws {
        let a = try peer(), b = try peer(), x = UUID(), y = UUID()
        try a.save(x, "Keep together")
        try a.save(y, "Other")
        b.rejected = y
        try b.reopen()
        let frame = try XCTUnwrap(a.next(b))
        XCTAssertThrowsError(try a.deliver(frame, to: b))
        XCTAssertNil(try b.title(x))
        XCTAssertNil(try b.title(y))
        XCTAssertEqual(try a.next(b), frame)
        XCTAssertThrowsError(try b.replica.receive(Data(frame.dropLast()), from: a.id, kinds: a.scope))
        try b.exec("CREATE TRIGGER reject_write BEFORE INSERT ON records BEGIN SELECT RAISE(ABORT,'injected'); END;")
        b.rejected = nil
        try b.reopen()
        XCTAssertThrowsError(try a.deliver(frame, to: b))
        XCTAssertNil(try b.title(x))
        try b.exec("DROP TRIGGER reject_write")
        try a.pump(b)
        XCTAssertEqual(try b.title(x), "Keep together")
        XCTAssertEqual(try b.title(y), "Other")
    }

    func testPaginationAndNoResendAfterRestart() throws {
        let a = try peer(), b = try peer()
        try a.exec("BEGIN")
        for n in 0..<230 { try a.save(UUID(), "Task \(n)") }
        try a.exec("COMMIT")
        try a.pump(b)
        XCTAssertEqual(try b.query("SELECT COUNT(*) FROM records"), "230")
        try a.reopen()
        try b.reopen()
        XCTAssertNil(try a.next(b))
        XCTAssertNil(try b.next(a))
    }

    func testAcknowledgeCountsOnlyFirstCompletedBatchAndChecksPermission() throws {
        let a = try peer(), b = try peer()
        for n in 0..<5 { try a.save(UUID(), "Task \(n)") }
        let packet = try XCTUnwrap(a.next(b))
        let delivery = try a.deliver(packet, to: b, ack: false)
        XCTAssertEqual(delivery.changedRecords, 5)
        XCTAssertEqual(delivery.acknowledgedRecords, 0)
        let reply = try XCTUnwrap(delivery.acknowledgment)
        XCTAssertThrowsError(try a.replica.receive(reply, from: b.id, kinds: ["note"]))
        XCTAssertEqual(try a.next(b), packet)
        XCTAssertEqual(try a.replica.receive(reply, from: b.id, kinds: a.scope).acknowledgedRecords, 5)
        XCTAssertEqual(try a.replica.receive(reply, from: b.id, kinds: a.scope).acknowledgedRecords, 0)
        XCTAssertNil(try a.next(b))
    }

    func testRestartWithIdenticalScopeRejectsRetiredGroupFrames() throws {
        let a = try peer(), b = try peer(), key = UUID()
        try a.save(key, "Pending")
        let packet = try XCTUnwrap(a.next(b))
        let oldSender = try XCTUnwrap(a.replica), oldReceiver = try XCTUnwrap(b.replica)
        try SyncReplica.pauseTracking(databaseURL: a.url)
        try a.reopen()
        try b.reopen()
        XCTAssertThrowsError(try oldSender.nextFrame(for: b.id, kinds: a.scope))
        XCTAssertThrowsError(try oldReceiver.receive(packet, from: a.id, kinds: b.scope))
        XCTAssertThrowsError(try oldReceiver.conflicts())
        XCTAssertThrowsError(try oldSender.forget(peer: b.id))
        XCTAssertNil(try b.title(key))
        try a.pump(b)
        XCTAssertEqual(try b.title(key), "Pending")
        XCTAssertNil(try a.next(b))
    }

    func testLongEditingSessionPreservesAnUnreviewedBranch() throws {
        let a = try peer(), b = try peer(), key = UUID()
        try a.save(key, "Original")
        try a.pump(b)
        try a.save(key, nil)
        try b.save(key, "Hidden branch")
        try a.pump(b)
        for i in 1...150 {
            try b.save(key, "편집 \(i)")
            let conflict = try XCTUnwrap(b.replica.conflicts().first)
            XCTAssertEqual(try ReplicaPeer.title(conflict.current), "편집 \(i)")
            XCTAssertEqual(try ReplicaPeer.title(conflict.alternate), "Hidden branch")
        }
        try b.pump(a)
        XCTAssertEqual(try a.title(key), "편집 150")
        XCTAssertEqual(try ReplicaPeer.title(a.replica.conflicts().first?.alternate), "Hidden branch")
    }

    func testCollapsedLocalConflictDoesNotHideNextPage() throws {
        let a = try peer(), b = try peer()
        for _ in 0..<3 {
            let key = UUID()
            try a.save(key, "Local")
            try b.save(key, "Other")
        }
        try a.pump(b)
        let initial = try a.replica.conflicts()
        XCTAssertEqual(initial.count, 3)
        // The first two rows now match the alternate exactly. Their dirty
        // keys are reconciled lazily when the review is opened.
        let writer = try ReplicaDatabase(url: a.url)
        for conflict in initial.prefix(2) {
            try writer.run("INSERT OR REPLACE INTO records(kind,id,json) VALUES('task',?,CAST(? AS TEXT))",
                           [conflict.recordID.uuidString], blob: try XCTUnwrap(conflict.alternate))
        }
        XCTAssertTrue(try a.replica.conflicts(limit: 0).isEmpty)
        let next = try a.replica.conflicts(limit: 1)
        XCTAssertEqual(next.first?.id, initial.last?.id)
        XCTAssertEqual(try a.replica.conflicts().map(\.id), next.map(\.id))
    }
}
