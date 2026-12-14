import Foundation

/// The CLI and MCP have one aggregate-only operation. Never serialize an
/// entry, note, title, quote, link, source ID or per-document count.
public struct WatchStatus: Equatable, Sendable, Encodable {
    public let sources: Int
    public let savedVersions: Int
    public let pendingChanges: Int

    public init(database: Database) throws {
        let generation = database.version
        let policy = try WatchPolicy.read(database)
        let visible = try database.all(WatchEntry.self).filter { entry in
            entry.noteID == nil || (try? policy.source(entry.noteID, in: database)) != nil
        }
        guard generation == database.version else { throw DaymarkError("The workspace changed. Check the counts again.") }
        sources = visible.count
        savedVersions = visible.reduce(0) { $0 + $1.versions.count }
        pendingChanges = visible.reduce(0) { $0 + $1.pending }
    }
}
