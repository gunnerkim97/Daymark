import Foundation
import SQLite3

/// Independent connections in the app and tools share one WAL. The lock serializes
/// use of a connection, including the complete body of a transaction.
public final class Database: @unchecked Sendable {
    public static var defaultURL: URL {
        if let path = ProcessInfo.processInfo.environment["DAYMARK_DATABASE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Daymark/Daymark.sqlite")
    }
    public let url: URL
    private let handle: OpaquePointer
    private let lock = NSRecursiveLock()
    private var depth = 0
    private var writes: Int64 = 0
    private let connectionID = UUID()
    // Only memoryQuery opts in. Statements are removed while borrowed, so a
    // nested callback can run the identical SQL without resetting its caller.
    private var memoryStatements = [String: OpaquePointer]()
#if !os(iOS)
    // Only row counts and the highest sequence are cached, by record kind.
    // Never hold record contents, approved scopes or retrieval results here.
    private var memoryStamps = [String: MemoryStamp]()
    private var stampVersion: (external: Int64, local: Int64)?
#endif
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(url: URL = Database.defaultURL, busyTimeoutMilliseconds: Int32 = 3000) throws {
        self.url = url
        let files = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !files.fileExists(atPath: dir.path) {
            try files.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        var db: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK, let db else {
            if let db { sqlite3_close_v2(db) }
            throw DaymarkError("Daymark could not open the database at \(url.path). Check permissions and disk space.")
        }
        self.handle = db
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        sqlite3_busy_timeout(db, max(0, busyTimeoutMilliseconds))
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = NORMAL")
        try execute("PRAGMA trusted_schema = OFF")
        try execute("""
        CREATE TABLE IF NOT EXISTS records (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL, id TEXT NOT NULL, json TEXT NOT NULL,
            UNIQUE(kind,id)
        );
        CREATE INDEX IF NOT EXISTS records_recent ON records(kind,seq DESC);
        """)
    }

    deinit {
        for statement in memoryStatements.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private var error: DaymarkError { DaymarkError(String(cString: sqlite3_errmsg(handle))) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error }
    }

    private func query(_ sql: String, _ params: [String] = [], reusable: Bool = false,
                       _ read: (OpaquePointer) throws -> Void = { _ in }) throws {
        let cache = reusable && sql.utf8.count <= 4_096
        let statement: OpaquePointer
        if cache, let available = memoryStatements.removeValue(forKey: sql) {
            statement = available
        } else {
            var handleSQL: OpaquePointer?
            let flags: UInt32 = cache ? UInt32(SQLITE_PREPARE_PERSISTENT) : 0
            guard sqlite3_prepare_v3(handle, sql, -1, flags, &handleSQL, nil) == SQLITE_OK,
                  let owned = handleSQL else { throw error }
            statement = owned
        }
        defer {
            // Reset the cursor before returning to the transaction. No query
            // argument, row lock or prior error may survive reuse.
            if cache, memoryStatements.count < 80, memoryStatements[sql] == nil,
               sqlite3_reset(statement) == SQLITE_OK, sqlite3_clear_bindings(statement) == SQLITE_OK {
                memoryStatements[sql] = statement
            } else {
                sqlite3_finalize(statement)
            }
        }
        for (i, value) in params.enumerated() {
            guard sqlite3_bind_text(statement, Int32(i + 1), value, -1, transient) == SQLITE_OK else { throw error }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try read(statement)
            case SQLITE_DONE: return
            default: throw error
            }
        }
    }

    /// Includes writes from this connection (SQLite data_version counts only other writers).
    public var version: Int64 {
        lock.lock()
        defer { lock.unlock() }
        var v: Int64 = 0
        try? query("PRAGMA data_version") { v = sqlite3_column_int64($0, 0) }
        return v &+ writes
    }

    @discardableResult
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let outer = depth == 0
        let point = "level_\(depth)"
        try execute(outer ? "BEGIN IMMEDIATE" : "SAVEPOINT \(point)")
        depth += 1
        defer { depth -= 1 }
        do {
            let value = try body()
            try execute(outer ? "COMMIT" : "RELEASE \(point)")
            return value
        } catch {
            try? execute(outer ? "ROLLBACK" : "ROLLBACK TO \(point); RELEASE \(point)")
            throw error
        }
    }

    public func all<T: Record>(_ type: T.Type, limit: Int? = nil) throws -> [T] {
        lock.lock()
        defer { lock.unlock() }
        let decoder = Self.decoder()
        var result = [T]()
        let suffix = limit.map { " LIMIT \(max(0, $0))" } ?? ""
        try query("SELECT json FROM records WHERE kind = ? ORDER BY seq DESC" + suffix, [T.kind]) {
            let data = Data(bytes: sqlite3_column_blob($0, 0), count: Int(sqlite3_column_bytes($0, 0)))
            result.append(try decoder.decode(T.self, from: data))
        }
        return result
    }

    public func get<T: Record>(_ type: T.Type, id: UUID) throws -> T? {
        lock.lock()
        defer { lock.unlock() }
        var item: T?
        try query("SELECT json FROM records WHERE kind=? AND id=?", [T.kind, id.uuidString]) {
            let data = Data(bytes: sqlite3_column_blob($0, 0), count: Int(sqlite3_column_bytes($0, 0)))
            item = try Self.decoder().decode(T.self, from: data)
        }
        return item
    }

    public func save<T: Record>(_ item: T) throws {
        let json = String(decoding: try Self.encoder().encode(item), as: UTF8.self)
        lock.lock()
        defer { lock.unlock() }
        try query("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)", [T.kind, item.id.uuidString, json])
        writes &+= 1
    }

    public func delete<T: Record>(_ type: T.Type, id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        try query("DELETE FROM records WHERE kind=? AND id=?", [T.kind, id.uuidString])
        writes &+= 1
    }

    public func backup(to destination: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        let files = FileManager.default
        guard !files.fileExists(atPath: destination.path) else { throw DaymarkError("Pick a new backup filename.") }
        // Keep the unfiltered image on this device even if the destination
        // is a shared drive or watched by a file sync provider.
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let snapshot = directory.appendingPathComponent("Workspace.sqlite")
        try query("VACUUM INTO ?", [snapshot.path])
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshot.path)
        try Self.removeSyncState(fromSnapshot: snapshot)
        try files.moveItem(at: snapshot, to: destination)
    }

    /// A backup carries the current records, never the device's delivery
    /// cursors, unresolved alternatives, tombstones or change-capture triggers.
    /// Only the private VACUUM copy is opened for cleanup. The archive reader
    /// still rejects unknown tables and triggers in selected files.
    private static func removeSyncState(fromSnapshot snapshot: URL) throws {
        let failure = DaymarkError("Couldn’t separate this device’s sync data from the backup. Check free space and try again.")
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(snapshot.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        defer { if let handle { sqlite3_close_v2(handle) } }
        guard status == SQLITE_OK, let handle,
              sqlite3_exec(handle, "PRAGMA trusted_schema=OFF", nil, nil, nil) == SQLITE_OK else { throw failure }
        var query: OpaquePointer?
        let check = "SELECT 1 FROM sqlite_schema WHERE type='table' AND name='sync_state'"
        guard sqlite3_prepare_v2(handle, check, -1, &query, nil) == SQLITE_OK, let query else { throw failure }
        let result = sqlite3_step(query)
        sqlite3_finalize(query)
        if result == SQLITE_DONE { return }
        guard result == SQLITE_ROW else { throw failure }
        // Removing sync_state also drops its indexes. Compact the copy again
        // so freed pages cannot expose private payloads in the exported file.
        let remove = """
            PRAGMA journal_mode=DELETE;
            PRAGMA secure_delete=ON;
            BEGIN IMMEDIATE;
            DROP TRIGGER IF EXISTS sync_added;
            DROP TRIGGER IF EXISTS sync_removed;
            DROP TRIGGER IF EXISTS sync_updated;
            DROP TRIGGER IF EXISTS sync_moved;
            DROP TABLE IF EXISTS sync_tracked;
            DROP TABLE IF EXISTS sync_session;
            DROP TABLE IF EXISTS sync_dirty;
            DROP TABLE IF EXISTS sync_sent;
            DROP TABLE sync_state;
            COMMIT;
            VACUUM;
            """
        guard sqlite3_exec(handle, remove, nil, nil, nil) == SQLITE_OK else { throw failure }
    }
}

/// A connection-scoped immutable read. Sequence numbers increase on every
/// replacement, so a row can retain its decoded value only while its exact
/// sequence survives. The sequence array is ordered newest first.
public struct RecordSnapshot<T: Record>: Sendable {
    public let items: [T]
    fileprivate let sequences: [Int64]
    fileprivate let source: UUID?
    fileprivate let zone: TimeZone
    public let decodedCount: Int
    /// Stable while contents and ordering stay the same on this connection.
    public let identity: UUID
}

extension Database {
    /// Refresh an ordered view without decoding the entire table on every
    /// edit. Each result comes from a single SELECT. Uncommitted reads can
    /// never provide reusable sequence numbers because rollback can reuse IDs.
    public func snapshot<T: Record>(_ type: T.Type, updating previous: RecordSnapshot<T>? = nil) throws -> RecordSnapshot<T> {
        lock.lock()
        defer { lock.unlock() }
        let zone = TimeZone.current
        let reusable = depth == 0 && previous?.source == connectionID && previous?.zone == zone
        let baseline = reusable ? previous : nil
        let highest = baseline?.sequences.first ?? 0
        if let baseline {
            var unchanged = false
            try query("SELECT COUNT(*), COALESCE(MAX(seq), 0) FROM records WHERE kind=?", [T.kind]) { line in
                unchanged = sqlite3_column_int64(line, 0) == baseline.items.count && sqlite3_column_int64(line, 1) == highest
            }
            // INSERT OR REPLACE always allocates a new seq, and a pure
            // deletion changes the count. No old row can move in place.
            if unchanged {
                return RecordSnapshot(items: baseline.items, sequences: baseline.sequences,
                                      source: connectionID, zone: zone, decodedCount: 0, identity: baseline.identity)
            }
        }
        let decoder = Self.decoder()
        var items = [T]()
        var sequences = [Int64]()
        let capacity = baseline?.items.count ?? 0
        items.reserveCapacity(capacity + 1)
        sequences.reserveCapacity(capacity + 1)
        var cursor = 0
        var decoded = 0
        // Returning NULL for reused rows avoids materializing large note
        // bodies and agent outputs in SQLite, and keeps the read atomic.
        let sql = """
            SELECT seq, CASE WHEN seq > \(highest) THEN json END
            FROM records WHERE kind = ? ORDER BY seq DESC
            """
        try query(sql, [T.kind]) { line in
            let seq = sqlite3_column_int64(line, 0)
            if seq > highest {
                let data = Data(bytes: sqlite3_column_blob(line, 1), count: Int(sqlite3_column_bytes(line, 1)))
                items.append(try decoder.decode(T.self, from: data))
                decoded += 1
            } else if let baseline {
                while cursor < capacity, baseline.sequences[cursor] > seq { cursor += 1 }
                guard cursor < capacity, baseline.sequences[cursor] == seq else {
                    throw DaymarkError("The workspace changed unexpectedly. Refresh it to continue.")
                }
                items.append(baseline.items[cursor])
                cursor += 1
            } else { throw DaymarkError("Invalid record sequence in this workspace.") }
            sequences.append(seq)
        }
        return RecordSnapshot(items: items, sequences: sequences, source: depth == 0 ? connectionID : nil,
                              zone: zone, decodedCount: decoded, identity: UUID())
    }
}

#if !os(iOS)
extension Database {
    /// Unlike equality of the value, the row sequence detects an edit and
    /// revert between the desktop review and a grouped write.
    func proposalSequence<T: Record>(_ type: T.Type, id: UUID) throws -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        var sequence: Int64?
        try query("SELECT seq FROM records WHERE kind = ? AND id = ?", [T.kind, id.uuidString]) {
            sequence = sqlite3_column_int64($0, 0)
        }
        return sequence
    }

    /// A new reference from a later module, layout or worker must survive
    /// Undo. Only rows written since this group are relevant. A local draft
    /// is not a live link and would independently fail its version checks.
    func checkProposalLinks(to created: Set<UUID>, after sequence: Int64) throws {
        guard !created.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        let identifiers = created.map { $0.uuidString }
        try query("SELECT json FROM records WHERE seq > ? AND kind != ?", [String(sequence), ChangeProposal.kind]) {
            guard let raw = sqlite3_column_text($0, 0) else { throw self.error }
            let text = String(cString: raw).uppercased()
            guard !identifiers.contains(where: { text.contains($0) }) else {
                throw DaymarkError("New work refers to a project or task from this proposal. Undo would break that link.")
            }
        }
    }
}

// Memory owns its secondary tables in a different SQLite file. Keep the
// same serialization and bindings as the workspace, including nested writes.
extension Database {
    func memoryQuery(_ sql: String, _ values: [String] = [], _ read: (OpaquePointer) throws -> Void = { _ in }) throws {
        lock.lock()
        defer { lock.unlock() }
        try query(sql, values, reusable: true, read)
    }

    func memorySchema(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try execute(sql)
    }

    /// Data versions are comparable on the same SQLite connection only.
    /// Reuse counts only within a pinned read snapshot, and only if no
    /// intervening external commits or local row changes were observed.
    /// A savepoint, writer or call outside an explicit read bypasses reuse.
    func memoryCounts(_ kinds: [String]) throws -> [String: MemoryStamp] {
        lock.lock()
        defer { lock.unlock() }
        var reusable = false
        if depth == 1, sqlite3_txn_state(handle, "main") == SQLITE_TXN_READ {
            var version: Int64?
            try query("PRAGMA main.data_version", reusable: true) { version = sqlite3_column_int64($0, 0) }
            if let version {
                let changes = sqlite3_total_changes64(handle)
                if stampVersion?.external != version || stampVersion?.local != changes {
                    memoryStamps.removeAll(keepingCapacity: true)
                    stampVersion = (version, changes)
                }
                reusable = true
            }
        }
        var result = [String: MemoryStamp]()
        let sql = "SELECT COUNT(*),COALESCE((SELECT seq FROM records WHERE kind=?1 ORDER BY seq DESC LIMIT 1),0) FROM records WHERE kind=?1"
        for kind in kinds {
            if reusable, let cached = memoryStamps[kind] {
                result[kind] = cached
                continue
            }
            try query(sql, [kind], reusable: true) { row in
                let current = MemoryStamp(count: Int(sqlite3_column_int64(row, 0)), latest: sqlite3_column_int64(row, 1))
                if reusable { memoryStamps[kind] = current }
                result[kind] = current
            }
        }
        return result
    }

    func memoryRead<T>(_ block: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        if depth > 0 { return try block() }
        try execute("BEGIN")
        depth += 1
        defer { depth -= 1 }
        do {
            let result = try block()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}

#endif
