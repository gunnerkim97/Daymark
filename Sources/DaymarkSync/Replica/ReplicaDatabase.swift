import Foundation
import SQLite3

/// Dedicated WAL connection. Keep schema work and mutation capture in one
/// transaction so changes by the app, CLI and other writers cannot fall between.
final class ReplicaDatabase {
    private let handle: OpaquePointer
    private let session = UUID().uuidString
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close_v2(db) }
            throw SyncReplicaError.storage
        }
        handle = db
        sqlite3_busy_timeout(db, 3000)
        try execute("PRAGMA trusted_schema=OFF")
    }

    deinit { sqlite3_close_v2(handle) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw SyncReplicaError.storage }
    }

    struct Row {
        fileprivate var stmt: OpaquePointer

        func number(_ column: Int32) -> Int64 { sqlite3_column_int64(stmt, column) }

        func text(_ column: Int32) -> String {
            String(decoding: data(column), as: UTF8.self)
        }

        func data(_ column: Int32) -> Data {
            guard let bytes = sqlite3_column_blob(stmt, column) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, column)))
        }
    }

    func run(_ sql: String, _ values: [String] = [], blob: Data? = nil, _ read: (Row) throws -> Void = { _ in }) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let stmt = prepared else {
            throw SyncReplicaError.storage
        }
        defer { sqlite3_finalize(stmt) }
        for (offset, value) in values.enumerated() {
            guard sqlite3_bind_text(stmt, Int32(offset + 1), value, Int32(value.utf8.count), transient) == SQLITE_OK else {
                throw SyncReplicaError.storage
            }
        }
        if let blob {
            let result = blob.withUnsafeBytes {
                sqlite3_bind_blob(stmt, Int32(values.count + 1), $0.baseAddress, Int32($0.count), transient)
            }
            guard result == SQLITE_OK else { throw SyncReplicaError.storage }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try read(Row(stmt: stmt))
            case SQLITE_DONE: return
            default: throw SyncReplicaError.storage
            }
        }
    }

    func setup(kinds: Set<String>) throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS sync_tracked(kind TEXT PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS sync_session(slot INTEGER PRIMARY KEY CHECK(slot=1), token TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS sync_dirty(kind TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY(kind,id));
            CREATE TABLE IF NOT EXISTS sync_state(
                seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, id TEXT NOT NULL,
                conflict INTEGER NOT NULL, heads BLOB NOT NULL, UNIQUE(kind,id));
            CREATE INDEX IF NOT EXISTS sync_by_change ON sync_state(kind,seq);
            CREATE INDEX IF NOT EXISTS sync_by_conflict ON sync_state(kind,conflict,seq);
            CREATE TABLE IF NOT EXISTS sync_sent(peer TEXT, kind TEXT, upto INTEGER NOT NULL, PRIMARY KEY(peer,kind));
            """)

        // Capture only identity. A later transaction reads the final committed
        // value or notices its absence. Never duplicate private values in a log.
        for (name, action, ref) in [("added", "INSERT", "NEW"), ("removed", "DELETE", "OLD"),
                                    ("updated", "UPDATE", "NEW"), ("moved", "UPDATE", "OLD")] {
            try execute("""
                CREATE TRIGGER IF NOT EXISTS sync_\(name) AFTER \(action) ON records
                WHEN EXISTS(SELECT 1 FROM sync_tracked WHERE kind=\(ref).kind)
                BEGIN
                    INSERT INTO sync_dirty(kind,id) SELECT \(ref).kind,\(ref).id
                    WHERE NOT EXISTS(SELECT 1 FROM sync_dirty WHERE kind=\(ref).kind AND id=\(ref).id);
                END;
                """)
        }
        // A restarted session can have exactly the same permissions as an
        // earlier group. Fence off old connections, including retained frames.
        try run("INSERT OR REPLACE INTO sync_session VALUES(1,?)", [session])
        let previous = try tracked()
        for kind in previous.subtracting(kinds) {
            try run("DELETE FROM sync_tracked WHERE kind=?", [kind])
            try run("DELETE FROM sync_dirty WHERE kind=?", [kind])
        }
        for kind in kinds.subtracting(previous) {
            try run("INSERT INTO sync_tracked VALUES(?)", [kind])
            // New permissions also capture changes made while sync was off.
            try run("INSERT OR IGNORE INTO sync_dirty SELECT kind,id FROM records WHERE kind=?", [kind])
            try run("INSERT OR IGNORE INTO sync_dirty SELECT kind,id FROM sync_state WHERE kind=?", [kind])
        }
    }

    func tracked() throws -> Set<String> {
        var result = Set<String>()
        var active = false
        try run("""
            SELECT COALESCE(kind,'') FROM sync_session LEFT JOIN sync_tracked ON 1
            WHERE slot=1 AND token=?
            """, [session]) { row in
            active = true
            let kind = row.text(0)
            if !kind.isEmpty { result.insert(kind) }
        }
        guard active else { throw SyncReplicaError.scope }
        return result
    }
}
