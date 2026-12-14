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
        func stamps(_ kinds: [String]) throws -> [String: MemoryStamp] {
            var result = [String: MemoryStamp]()
            for kind in kinds {
                try db.memoryQuery("SELECT COUNT(*),COALESCE(MAX(seq),0) FROM records WHERE kind=?", [kind]) {
                    result[kind] = MemoryStamp(count: Int(sqlite3_column_int64($0, 0)), latest: sqlite3_column_int64($0, 1))
                }
            }
            return result
        }
        rules = try stamps([MemoryResolution.kind, MemoryAlias.kind])
        sources = try stamps(policy.sourceKinds.sorted())
    }

    func requiresRebuild(from old: MemoryScan?) -> Bool {
        guard let old, old.scope == scope, old.fileID == fileID, old.rules[MemoryAlias.kind] == rules[MemoryAlias.kind] else { return true }
        let oldReview = old.rules[MemoryResolution.kind] ?? .empty
        let current = rules[MemoryResolution.kind] ?? .empty
        if current.count < oldReview.count || current.latest < oldReview.latest { return true }
        return sources.contains { kind, current in current.latest < (old.sources[kind] ?? .empty).latest && current.count > 0 }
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
        guard [AgentRun.kind, "diaryEntry"].contains(key.kind), let row = try memoryRow(key) else {
            throw DaymarkError("Choose a saved diary entry or a specific completed agent run.")
        }
        return MemoryPermission(source: key, revision: MemoryKey.digest(row.data))
    }
}
