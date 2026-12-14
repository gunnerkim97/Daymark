import Foundation
import SQLite3

func memoryText(_ row: OpaquePointer, _ column: Int32 = 0) -> String {
    guard let string = sqlite3_column_text(row, column) else { return "" }
    return String(cString: string)
}

func memoryData(_ row: OpaquePointer, _ column: Int32 = 0) -> Data {
    let count = Int(sqlite3_column_bytes(row, column))
    guard let data = sqlite3_column_blob(row, column), count > 0 else { return Data() }
    return Data(bytes: data, count: count)
}

struct MemoryStamp: Codable, Equatable, Sendable {
    let count: Int
    let latest: Int64
    static let empty = MemoryStamp(count: 0, latest: 0)
}

struct MemoryScan: Codable, Equatable, Sendable {
    let scope: String
    let fileID: UInt64
    let rules: [String: MemoryStamp]
    let sources: [String: MemoryStamp]

    init(_ db: Database, _ policy: MemoryScope) throws {
        scope = policy.fingerprint
        let attributes = try FileManager.default.attributesOfItem(atPath: db.url.path)
        fileID = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        var revisions = try db.memoryCounts([MemoryResolution.kind, MemoryAlias.kind, MemoryOriginReview.kind,
                                            MemoryPriorities.kind])
        // No change to preexisting checkpoints until the first project choice.
        if revisions[MemoryPriorities.kind] == .empty { revisions[MemoryPriorities.kind] = nil }
        rules = revisions
        sources = try db.memoryCounts(policy.sourceKinds.sorted())
    }

    func requiresRebuild(from old: MemoryScan?, workspace: Database) throws -> Bool {
        guard let old, old.scope == scope, old.fileID == fileID, old.rules[MemoryAlias.kind] == rules[MemoryAlias.kind] else { return true }
        let oldOrigins = old.rules[MemoryOriginReview.kind] ?? .empty
        let currentOrigins = rules[MemoryOriginReview.kind] ?? .empty
        if currentOrigins.count < oldOrigins.count || currentOrigins.latest < oldOrigins.latest { return true }
        let oldReview = old.rules[MemoryResolution.kind] ?? .empty
        let current = rules[MemoryResolution.kind] ?? .empty
        if current.count < oldReview.count || current.latest < oldReview.latest { return true }
        // MAX(seq) for one kind can move backwards when its newest record
        // is deleted. AUTOINCREMENT keeps the allocator at or above every
        // previous row even then. A smaller set with a surviving allocator
        // can use delta's ID reconciliation without dropping other receipts.
        // Regressing counters, nonshrinking sets or a changed file still reset.
        var checkSequence = false
        for (kind, value) in sources {
            let previous = old.sources[kind] ?? .empty
            if value.latest < previous.latest {
                if value.count >= previous.count { return true }
                checkSequence = true
            }
        }
        guard checkSequence else { return false }
        let prior = max(old.sources.values.map(\.latest).max() ?? 0, old.rules.values.map(\.latest).max() ?? 0)
        var high: Int64 = 0
        try workspace.memoryQuery("SELECT seq FROM sqlite_sequence WHERE name='records'") { row in
            high = sqlite3_column_int64(row, 0)
        }
        return high < prior
    }

    /// Most calls with changes touch only a handful of rows. Fetch only
    /// their keys. Compare the expected count, then inspect IDs for a kind
    /// only if a deletion occurred. No JSON decoding for unchanged records.
    func delta(from old: MemoryScan?, workspace: Database, cache: Database) throws -> Set<MemorySourceKey> {
        var result = Set<MemorySourceKey>()
        for (kind, current) in sources {
            let before = old?.sources[kind] ?? .empty
            if current == before { continue }
            var newCount = 0
            try workspace.memoryQuery("SELECT id FROM records WHERE kind=? AND seq>?", [kind, String(before.latest)]) { row in
                guard let id = UUID(uuidString: memoryText(row)) else { throw DaymarkError("A memory source has an invalid ID.") }
                let key = MemorySourceKey(kind: kind, id: id)
                result.insert(key)
                if old == nil { newCount += 1; return }
                var known = false
                try cache.memoryQuery("SELECT 1 FROM catalog WHERE origin=?", [key.key]) { _ in known = true }
                if !known { newCount += 1 }
            }
            if before.count + newCount != current.count {
                var remaining = Set<String>()
                try workspace.memoryQuery("SELECT id FROM records WHERE kind=?", [kind]) { remaining.insert(memoryText($0)) }
                try cache.memoryQuery("SELECT record FROM catalog WHERE kind=?", [kind]) { row in
                    let raw = memoryText(row)
                    if !remaining.contains(raw), let id = UUID(uuidString: raw) {
                        result.insert(MemorySourceKey(kind: kind, id: id))
                    }
                }
            }
        }
        return result
    }
}

extension Database {
    func memoryRow(_ key: MemorySourceKey) throws -> MemorySourceRow? {
        var result: MemorySourceRow?
        try memoryQuery("SELECT seq,json FROM records WHERE kind=? AND id=?", [key.kind, key.id.uuidString]) { row in
            result = MemorySourceRow(key: key, sequence: sqlite3_column_int64(row, 0), data: memoryData(row, 1))
        }
        return result
    }

    public func memoryPermission(for key: MemorySourceKey) throws -> MemoryPermission {
        try memoryRead {
            guard [AgentRun.kind, DiaryEntry.kind].contains(key.kind), let row = try memoryRow(key) else {
                throw DaymarkError("Choose a saved diary entry or a specific completed agent run.")
            }
            let revision = MemoryKey.digest(row.data)
            guard key.kind == AgentRun.kind else { return MemoryPermission(source: key, revision: revision) }
            let run = try row.decode(AgentRun.self)
            guard run.status.isTerminal else { throw DaymarkError("Select a finished run.") }
            var project: UUID?
            if let taskID = run.taskID {
                // Keep a missing parent distinct from a real unassigned task.
                // The picker can still list the run and offer to revoke it.
                guard let task = try get(WorkItem.self, id: taskID) else {
                    return MemoryPermission(source: key, revision: revision, projectBinding: nil)
                }
                project = task.projectID
                if let project, try get(Project.self, id: project) == nil {
                    return MemoryPermission(source: key, revision: revision, projectBinding: nil)
                }
            }
            return MemoryPermission(source: key, revision: revision, projectBinding: MemoryPermission.binding(project))
        }
    }
}
