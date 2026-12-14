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
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(url: URL = Database.defaultURL) throws {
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
        sqlite3_busy_timeout(db, 3000)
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

    deinit { sqlite3_close_v2(handle) }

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

    private func query(_ sql: String, _ params: [String] = [], _ read: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error }
        defer { sqlite3_finalize(statement) }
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
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw DaymarkError("Pick a new backup filename.") }
        try query("VACUUM INTO ?", [destination.path])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }
}
