import Foundation
import SQLite3
import XCTest
@testable import DaymarkSync

/// Independent app-style SQL writers exercise capture, real TCP framing,
/// scope negotiation, acknowledgments, merge and persistence in one test.
final class SessionTests: XCTestCase {
    private struct Entry: Codable {
        let id: UUID
        let title: String
    }

    private final class Device: @unchecked Sendable {
        let id = UUID()
        let url: URL
        let db: ReplicaDatabase
        private let lock = NSLock()
        private var latest = SyncStatus()
        private(set) var session: SyncSession?
        var status: SyncStatus { lock.withLock { latest } }

        init(_ directory: URL) throws {
            url = directory.appendingPathComponent(id.uuidString + ".sqlite")
            var handle: OpaquePointer?
            guard sqlite3_open(url.path, &handle) == SQLITE_OK else { throw SyncReplicaError.storage }
            defer { sqlite3_close(handle) }
            let sql = """
                PRAGMA journal_mode=WAL;
                CREATE TABLE records (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    kind TEXT NOT NULL, id TEXT NOT NULL, json TEXT NOT NULL,
                    UNIQUE(kind,id)
                );
                """
            guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw SyncReplicaError.storage }
            db = try ReplicaDatabase(url: url)
        }

        func start(_ invite: SyncInvitation, kinds: Set<String> = ["task"]) throws {
            stop()
            let session = try SyncSession(databaseURL: url, deviceID: id, kinds: kinds, loopbackOnly: true,
                validate: { kind, recordID, data in
                    let entry = try JSONDecoder().decode(Entry.self, from: data)
                    guard entry.id == recordID, !entry.title.isEmpty, kinds.contains(kind)
                    else { throw SyncReplicaError.invalid }
                }, update: { [weak self] status in
                    guard let self else { return }
                    self.lock.withLock { self.latest = status }
                })
            self.session = session
            try session.start(invite)
        }

        func stop() {
            session?.stop()
            session = nil
            lock.withLock { latest = SyncStatus() }
        }

        func write(_ record: UUID, _ title: String, kind: String = "task") throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let data = try encoder.encode(Entry(id: record, title: title))
            try db.run("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,CAST(? AS TEXT))",
                       [kind, record.uuidString], blob: data)
        }

        func delete(_ record: UUID) throws {
            try db.run("DELETE FROM records WHERE kind='task' AND id=?", [record.uuidString])
        }

        func title(_ record: UUID, kind: String = "task") throws -> String? {
            var title: String?
            try db.run("SELECT json FROM records WHERE kind=? AND id=?", [kind, record.uuidString]) {
                title = try JSONDecoder().decode(Entry.self, from: $0.data(0)).title
            }
            return title
        }

        func state(_ record: UUID, kind: String = "task") throws -> [ReplicaVersion] {
            var versions = [ReplicaVersion]()
            try db.run("SELECT heads FROM sync_state WHERE kind=? AND id=?", [kind, record.uuidString]) {
                versions = try PropertyListDecoder().decode([ReplicaVersion].self, from: $0.data(0))
            }
            return versions
        }

        func latestRecordSequence() throws -> Int64 {
            var value: Int64 = 0
            try db.run("SELECT COALESCE(MAX(seq),0) FROM records") { value = $0.number(0) }
            return value
        }
    }

    private func devices() throws -> [Device] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return try (0..<3).map { _ in try Device(directory) }
    }

    private func eventually(_ reason: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if try condition() { return }
            Thread.sleep(forTimeInterval: 0.02)
        } while Date() < deadline
        XCTFail(reason)
    }

    private func connect(_ devices: [Device]) throws {
        let participants = try devices.map { try XCTUnwrap($0.session).transport }
        try eventually("Loopback listeners should become ready") {
            participants.allSatisfy { $0.loopbackRecord != nil }
        }
        let addresses = try participants.map { try XCTUnwrap($0.loopbackRecord) }
        participants.forEach { $0.discoverLoopback(addresses) }
        try eventually("Every pair should negotiate an authenticated scope") {
            devices.allSatisfy { $0.status.peerCount == devices.count - 1 }
        }
    }

    func testThreeDatabasesNarrowAndReopenKindsAfterOfflineEdits() throws {
        let all = try devices()
        defer { all.forEach { $0.stop() } }
        let mac = all[0], phone = all[1], tablet = all[2]
        let invitation = try SyncInvitation.create()
        let task = UUID(), privateNote = UUID(), other = UUID()
        let full: Set<String> = ["task", "note"]
        try mac.write(task, "Start")
        try mac.write(privateNote, "Original", kind: "note")
        try phone.write(other, "Independent")
        try mac.start(invitation, kinds: full)
        try phone.start(invitation)
        try tablet.start(invitation, kinds: full)
        try connect(all)
        try eventually("Initial records from both writers should converge") {
            try all.allSatisfy { try $0.title(task) == "Start" && $0.title(other) == "Independent" }
                && tablet.title(privateNote, kind: "note") == "Original"
        }
        XCTAssertEqual(phone.status.sharedKinds, ["task"])
        XCTAssertNil(try phone.title(privateNote, kind: "note"))
        XCTAssertTrue(try phone.state(privateNote, kind: "note").isEmpty)
        try phone.write(task, "휴대폰에서 완료")
        try tablet.delete(other)
        try eventually("A remote edit and tombstone should survive forwarding") {
            try all.allSatisfy {
                try $0.title(task) == "휴대폰에서 완료" && $0.title(other) == nil
                    && $0.state(other).first?.digest.isEmpty == true
            }
        }
        for device in all {
            let versions = try device.state(task)
            XCTAssertEqual(versions.count, 1)
            XCTAssertEqual(versions.first?.clock, [mac.id.uuidString: 1, phone.id.uuidString: 1])
            XCTAssertTrue(device.status.conflicts.isEmpty)
        }

        mac.stop()
        try eventually("The remaining mobile peers should keep their direct link") {
            phone.status.peerCount == 1 && tablet.status.peerCount == 1
        }
        try tablet.write(task, "Mac asleep")
        try tablet.write(privateNote, "Newer", kind: "note")
        try eventually("The phone should receive the edit directly") { try phone.title(task) == "Mac asleep" }
        XCTAssertEqual(try mac.title(task), "휴대폰에서 완료")
        try mac.start(invitation)
        try connect(all)
        try eventually("A restarted replica should catch up with its narrower scope") {
            try mac.title(task) == "Mac asleep"
        }
        XCTAssertEqual(mac.status.sharedKinds, ["task"])
        XCTAssertEqual(try mac.title(privateNote, kind: "note"), "Original")
        try mac.start(invitation, kinds: full)
        try connect(all)
        try eventually("Restoring note permission should resume pending changes") {
            try mac.title(privateNote, kind: "note") == "Newer"
        }
        XCTAssertNil(try phone.title(privateNote, kind: "note"))
        XCTAssertTrue(try phone.state(privateNote, kind: "note").isEmpty)
        XCTAssertTrue(try all.allSatisfy { try $0.title(other) == nil })
    }

    func testThreeDeviceReconnectPreservesSingleVersionsAndChunkedPayload() throws {
        let all = try devices()
        defer { all.forEach { $0.stop() } }
        let mac = all[0], phone = all[1], tablet = all[2]
        let invitation = try SyncInvitation.create()
        for device in all { try device.start(invitation) }
        try connect(all)
        let record = UUID()
        let title = String(repeating: "가", count: 200_000)
        try mac.write(record, title)
        try eventually("A multi-frame record should arrive in all three databases") {
            try all.allSatisfy { try $0.title(record) == title && $0.state(record).count == 1 }
        }
        let original = try all.map { try $0.latestRecordSequence() }
        try XCTUnwrap(phone.session).transport.interruptLoopback(tablet.id)
        try eventually("The two affected peers should lose their direct link") {
            phone.status.peerCount == 1 && tablet.status.peerCount == 1
        }
        try eventually("Both should reconnect without rediscovery or manual retry") {
            all.allSatisfy { $0.status.peerCount == 2 }
        }
        // A later, independent edit is a barrier for pending old traffic.
        let barrier = UUID()
        try phone.write(barrier, "Reconnected")
        try eventually("The mesh should still accept new writes") {
            try all.allSatisfy { try $0.title(barrier) == "Reconnected" }
        }
        for (index, device) in all.enumerated() {
            let versions = try device.state(record)
            XCTAssertEqual(versions.count, 1)
            XCTAssertEqual(versions.first?.clock, [mac.id.uuidString: 1])
            XCTAssertEqual(try device.latestRecordSequence(), original[index] + 1)
            XCTAssertTrue(device.status.conflicts.isEmpty)
        }
    }

    func testConcurrentOfflineEditsThenOneResolutionConvergeAcrossThreeDevices() throws {
        let all = try devices()
        defer { all.forEach { $0.stop() } }
        let invitation = try SyncInvitation.create()
        let record = UUID()
        try all[0].write(record, "Initial")
        for device in all { try device.start(invitation) }
        try connect(all)
        try eventually("The common version should arrive before editing offline") {
            try all.allSatisfy { try $0.title(record) == "Initial" && $0.state(record).count == 1 }
        }
        all.forEach { $0.stop() }
        try all[1].write(record, "Phone")
        try all[2].write(record, "Tablet")
        for device in all { try device.start(invitation) }
        try connect(all)
        try eventually("All devices should expose both versions of the offline edit") {
            try all.allSatisfy { try $0.state(record).count == 2 && $0.status.conflicts.count == 1 }
        }
        let conflict = try XCTUnwrap(all[0].status.conflicts.first)
        XCTAssertEqual(Set(all.compactMap { $0.status.conflicts.first?.id }), [conflict.id])
        let chosen = try JSONDecoder().decode(Entry.self, from: XCTUnwrap(conflict.alternate))
        try XCTUnwrap(all[0].session).resolve(conflict, useAlternate: true)
        try eventually("Resolution must supersede both branches on every replica") {
            try all.allSatisfy {
                try $0.title(record) == chosen.title && $0.state(record).count == 1 && $0.status.conflicts.isEmpty
            }
        }
        XCTAssertTrue(all.allSatisfy { $0.status.problem == nil })
    }

    func testLocalEditsRefreshOutstandingConflictEvenWithoutPeers() throws {
        let all = try devices()
        defer { all.forEach { $0.stop() } }
        let mac = all[0], phone = all[1], record = UUID()
        let invitation = try SyncInvitation.create()
        try mac.write(record, "First edit")
        try phone.write(record, "Second edit")
        try mac.start(invitation)
        try phone.start(invitation)
        try connect([mac, phone])
        try eventually("Both peers should offer the same choice") {
            mac.status.conflicts.count == 1 && mac.status.conflicts.first?.id == phone.status.conflicts.first?.id
        }
        phone.stop()
        try eventually("The Mac should be working offline") { mac.status.peerCount == 0 }
        let original = try XCTUnwrap(mac.status.conflicts.first)
        let alternate = try XCTUnwrap(original.alternate)
        let other = try JSONDecoder().decode(Entry.self, from: alternate)

        // A separate app or CLI writer can change the displayed value while
        // the conflict panel stays open, even when there is no incoming traffic.
        try mac.write(record, "로컬 수정")
        try eventually("The current side should reflect the new title") {
            guard let current = mac.status.conflicts.first?.current else { return false }
            return try JSONDecoder().decode(Entry.self, from: current).title == "로컬 수정"
        }
        XCTAssertNotEqual(mac.status.conflicts.first?.id, original.id)
        XCTAssertEqual(mac.status.conflicts.first?.alternate, alternate)
        try mac.delete(record)
        try eventually("A local deletion should leave the other edit available") {
            let conflicts = mac.status.conflicts
            return conflicts.count == 1 && conflicts[0].current == nil && conflicts[0].alternate == alternate
        }
        try mac.write(record, other.title)
        try eventually("Identical content should remove the obsolete choice") { mac.status.conflicts.isEmpty }
        try phone.start(invitation)
        try connect([mac, phone])
        try eventually("Both devices should converge after the edit") {
            try phone.title(record) == other.title && phone.status.conflicts.isEmpty
        }
        XCTAssertNil(mac.status.problem)
    }
}
