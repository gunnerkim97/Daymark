import Foundation

/// The only extra persistent record. File names and content remain on the
/// existing MemoryFile records. There is no URL, bookmark or grant here.
struct MemoryCollectionLink: Record {
    static let kind = "memoryCollection"
    struct Member: Codable, Equatable, Sendable {
        let id: UUID
        let pathDigest: String
        /// Exact bytes checked by the current file screening rules at save.
        /// Used only for summary counts. Text previews always recheck access.
        let screenedRevision: String
        init(_ file: MemoryFile, screenedRevision: String) {
            id = file.id
            pathDigest = MemoryKey.fingerprint(file.name)
            self.screenedRevision = screenedRevision
        }
    }
    let id: UUID
    let origin: String
    let projectID: UUID?
    var members: [Member]

    /// A manual replacement is a new individual selection. Future folder
    /// reviews must never overwrite that choice through an obsolete mapping.
    static func detach(_ id: UUID, in db: Database) throws {
        var matches = [Self]()
        try db.memoryQuery("SELECT json FROM records WHERE kind=? AND instr(json,?)>0", [kind, id.uuidString]) { row in
            var value = try Database.decoder().decode(Self.self, from: memoryData(row))
            let count = value.members.count
            value.members.removeAll { $0.id == id }
            if value.members.count != count { matches.append(value) }
        }
        for value in matches {
            if value.members.isEmpty { try db.delete(Self.self, id: value.id) }
            else { try db.save(value) }
        }
    }
}

/// Desktop-only folder comparison. A plan cannot be reconstituted by a tool,
/// downloaded from a client or used against another database.
public enum MemoryCollection {
    public struct Summary: Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let projectID: UUID?
        public let projectName: String?
        public let sample: String
        public let files: Int
        public let updated: Date
        let sequence: Int64
        let database: URL
        let accessFingerprint: String
        let projectSequence: Int64?
    }

    public enum Status: String, Sendable, CaseIterable {
        case changed = "Changed"
        case new = "New"
        case ambiguous = "Ambiguous"
        case missing = "Missing"
        case unchecked = "Unchecked"
        case same = "Unchanged"

        public var selectable: Bool { self == .new || self == .changed }
    }

    public enum Issue: String, Sendable {
        case duplicate = "Multiple files contain this text. Keep only one in the selected folder before trying again."
        case saved = "Another copy in this project already has this text. Check any move or rename before adding a copy."
        case name = "Similar names differ in capitalization or Unicode spelling. Match the saved spelling exactly or choose a distinct name."
        case occupied = "A separate copy in this project already uses this name. Use a different name or manage the single copy in Sources."
        case missing = "This name was absent from the inspected folder. Your saved copy stays in Memory."
        case unchecked = "Daymark couldn’t verify this name. The scan may be incomplete or the file may have been skipped. Your saved copy stays in Memory."
    }

    public struct Row: Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let status: Status
        public let issue: Issue?
        public let saved: String?
        public let incoming: String?
        public var selectable: Bool { status.selectable }
        public var bytes: Int { (incoming ?? saved ?? "").utf8.count }
        public var relativeName: String { String(name.drop(while: { $0 != "/" }).dropFirst()) }
        let sequence: Int64?
        let stamp: String?
    }

    struct Snapshot: Equatable, Sendable {
        let database: URL
        let fileID: UInt64
        let fingerprint: String
        let counts: [String: MemoryStamp]
        let parentSequence: Int64?
    }

    public struct Plan: Sendable, Identifiable {
        public let id: UUID
        public let name: String
        public let projectName: String?
        public let rows: [Row]
        public let skipped: Int
        public let limited: Bool
        public let unavailable: Int
        public var incomplete: Bool { limited || unavailable > 0 }
        public var projectID: UUID? { link.projectID }
        public var firstImport: Bool { link.members.isEmpty }
        public var collectionID: UUID { link.id }
        let folder: URL
        let diskRevision: String
        let workspace: Snapshot
        let link: MemoryCollectionLink
        let storedBytes: Int
        let savedRevisions: [UUID: String]

        /// Counts and sequence stamps catch normal writes, including rewrites
        /// with identical bytes. Also reject in-place changes to any member.
        /// One read per member is bounded by the same 120-file limit.
        func verifyMembers(in db: Database) throws {
            for (id, revision) in savedRevisions {
                try Task.checkCancellation()
                let key = MemorySourceKey(kind: MemoryFile.kind, id: id)
                guard let row = try db.memoryRow(key), MemoryKey.digest(row.data) == revision else {
                    throw MemoryCollection.changed
                }
            }
        }

        public func issue(selecting ids: Set<UUID>) -> String? {
            let choices = rows.filter { ids.contains($0.id) && $0.selectable }
            guard choices.count == ids.count, !choices.isEmpty else {
                return "Choose new or changed files from this review."
            }
            let count = link.members.count + choices.filter { $0.status == .new }.count
            let total = choices.reduce(storedBytes) { $0 + $1.bytes - ($1.saved?.utf8.count ?? 0) }
            guard count <= MemoryImport.fileLimit, total <= MemoryImport.byteLimit else {
                return "Each saved folder holds up to 120 copies and 6 MB. Choose fewer files or remove older copies in Sources."
            }
            return nil
        }
    }

    public struct Outcome: Sendable {
        public let added: Int
        public let replaced: Int
        public let collectionID: UUID
    }

    static var changed: DaymarkError {
        DaymarkError("Saved copies, access or the project changed. Reopen the folder for a fresh comparison.")
    }
}

/// Reuse the byte-exact comparison used by Watchlist. Large inputs can still
/// be inspected in full without allocating an unbounded line matrix.
public struct MemoryCollectionDiff: Sendable {
    public let before: [WatchLine]
    public let after: [WatchLine]
    public let changes: [WatchChange]

    public init(_ row: MemoryCollection.Row) throws {
        guard let old = row.saved, let fresh = row.incoming else {
            throw DaymarkError("Choose a file with two versions to compare.")
        }
        before = try WatchLine.read(old)
        after = try WatchLine.read(fresh)
        changes = try WatchDiff.compare(before, after)
    }
}
