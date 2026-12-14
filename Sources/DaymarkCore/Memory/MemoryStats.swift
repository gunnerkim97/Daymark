import Foundation

public struct MemoryFrequency: Codable, Sendable, Equatable, Identifiable {
    public var id: String { fact.id }
    public let fact: MemoryFact
    public let count: Int
}

/// Estimates for requests using a prior receipt, before any provider costs.
public struct MemoryTransferStats: Codable, Sendable, Equatable {
    public let requests: Int
    public let reusedLines: Int
    public let droppedLines: Int
    public let incrementalTokens: Int
    public let reassembledTokens: Int
}

public struct MemoryStats: Codable, Sendable, Equatable {
    public let entities: Int
    public let relationships: Int
    public let evidence: Int
    public let sources: Int
    public let pendingReview: Int
    public let conflicts: Int
    public let inactive: Int
    public let upcoming: Int
    public let vectors: Int
    public let pendingVectors: Int
    public let unsupported: Int
    public let indexBytes: Int?
    public let catalogBytes: Int?
    public let synced: Date?
    public let receipts: Int
    public let sessions: Int
    public let estimatedTokens: Int
    public let baselineTokens: Int
    public let lastMilliseconds: Double?
    public let medianMilliseconds: Double?
    public let transfers: MemoryTransferStats?
    public var estimatedSavings: Int { max(0, baselineTokens - estimatedTokens) }
}

public struct MemorySourceSummary: Sendable, Equatable, Identifiable {
    public let key: MemorySourceKey
    public let title: String
    public let revision: String
    public let count: Int
    public var id: String { key.key }
}

extension MemoryService {
    public func stats(project: UUID? = nil) throws -> MemoryStats {
        try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            let args = project.map { [$0.uuidString] } ?? []
            let suffix = project == nil ? "" : " AND project=?"
            func count(_ condition: String) throws -> Int {
                try store.count("SELECT count(*) FROM facts INDEXED BY summary WHERE " + condition + suffix, args)
            }
            let raw = try store.index.stats()
            let scoped = project != nil
            let nodes = try scoped ? store.count("""
                SELECT count(*) FROM (
                    SELECT subject FROM facts WHERE active=1 AND project=?
                    UNION SELECT object FROM facts WHERE active=1 AND project=?
                )
                """, args + args) : raw.nodes
            let vectors = try scoped ? store.count("""
                SELECT count(*) FROM representations r JOIN facts f ON r.fact=f.id WHERE f.project=?
                """, args) : raw.vectors
            let sources = try store.sourceTotals(project: project).sources
            let evidence = try store.count("""
                SELECT COALESCE(sum(supportSize),0) FROM facts INDEXED BY summary WHERE active=1
                """ + suffix, args)
            let conflicts = try store.count("""
                SELECT count(*) FROM facts a INDEXED BY endpoints JOIN facts b INDEXED BY endpoints
                ON b.subject=a.subject AND b.project=a.project AND b.predicate=a.predicate AND a.id<b.id
                WHERE a.active=1 AND b.active=1 AND
                ((a.object=b.object AND a.negated<>b.negated) OR
                 (a.exclusive=1 AND a.object<>b.object AND a.negated=0 AND b.negated=0))
                """ + (scoped ? " AND a.project=?" : ""), args)
            let state = try store.state()
            struct Counts: Decodable {
                let session: Bool
                let estimatedTokens, baselineTokens: Int
                let milliseconds: Double
                let reuse: MemoryReuseMetrics?
            }
            let history = try store.read(Counts.self, "SELECT body FROM receipts WHERE 1=1" + suffix + " ORDER BY time DESC", args)
            let times = history.map(\.milliseconds).sorted()
            let returning = history.compactMap { entry in entry.reuse.map { ($0, entry.estimatedTokens) } }
            let transfers = returning.isEmpty ? nil : MemoryTransferStats(
                requests: returning.count,
                reusedLines: returning.reduce(0) { $0 + $1.0.reused },
                droppedLines: returning.reduce(0) { $0 + $1.0.dropped },
                incrementalTokens: returning.reduce(0) { $0 + $1.0.incrementalTokens },
                reassembledTokens: returning.reduce(0) { $0 + $1.1 })
            var bytes = 0
            if !scoped {
                for ending in ["", "-wal", "-shm"] {
                    let size = try? FileManager.default.attributesOfItem(atPath: store.db.url.path + ending)[.size] as? NSNumber
                    bytes += size?.intValue ?? 0
                }
            }
            return try MemoryStats(
                entities: nodes, relationships: scoped ? count("active=1") : raw.edges,
                evidence: evidence, sources: sources,
                pendingReview: count("active=1 AND trust IN ('proposal','inference','speculative')"),
                conflicts: conflicts, inactive: count("active=0 AND changeAt IS NULL"),
                upcoming: count("active=0 AND changeAt IS NOT NULL AND trust!='rejected'"),
                vectors: vectors, pendingVectors: count("pending=1"), unsupported: count("pending=2"),
                indexBytes: scoped ? nil : raw.bytes, catalogBytes: scoped ? nil : bytes,
                synced: scoped ? nil : state?.synced, receipts: history.count,
                sessions: history.filter(\.session).count, estimatedTokens: history.reduce(0) { $0 + $1.estimatedTokens },
                baselineTokens: history.reduce(0) { $0 + $1.baselineTokens }, lastMilliseconds: history.first?.milliseconds,
                medianMilliseconds: times.isEmpty ? nil : (times[(times.count - 1) / 2] + times[times.count / 2]) * 0.5,
                transfers: transfers)
        }
    }

    public func frequent(project: UUID? = nil, limit: Int = 10) throws -> [MemoryFrequency] {
        try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            let filters = project == nil ? "" : " AND f.project=? AND r.project=?"
            let args = project.map { [$0.uuidString, $0.uuidString] } ?? []
            let query = """
                SELECT f.id,count(*) AS uses FROM retrieved t JOIN facts f ON f.id=t.fact
                JOIN receipts r ON r.id=t.receipt WHERE f.active=1
                """ + filters + " GROUP BY f.id ORDER BY uses DESC, f.id LIMIT ?"
            var result = [MemoryFrequency]()
            try store.db.memoryQuery(query, args + [String(min(100, max(1, limit)))]) { row in
                guard let fact = try store.fact(memoryText(row), project: project) else { return }
                result.append(MemoryFrequency(fact: fact, count: Int(memoryText(row, 1)) ?? 0))
            }
            return result
        }
    }

    public func sources(project: UUID? = nil, search: String = "", limit: Int = 50, offset: Int = 0) throws -> [MemorySourceSummary] {
        try requireDesktop()
        return try withIndex { store, _, _ in
            var sql = "SELECT kind,record,title,revision,occurrences FROM catalog WHERE occurrences>0"
            var params = [String]()
            if let project { sql += " AND project=?"; params.append(project.uuidString) }
            if !search.isEmpty { sql += " AND instr(lower(title),lower(?))>0"; params.append(search) }
            var values = [MemorySourceSummary]()
            params += [String(min(500, max(1, limit))), String(max(0, offset))]
            try store.db.memoryQuery(sql + " ORDER BY title COLLATE NOCASE,origin LIMIT ? OFFSET ?", params) { row in
                if let id = UUID(uuidString: memoryText(row, 1)) {
                    values.append(.init(key: .init(kind: memoryText(row), id: id), title: memoryText(row, 2),
                                        revision: memoryText(row, 3), count: Int(memoryText(row, 4)) ?? 0))
                }
            }
            return values
        }
    }

    /// One consistent export of the currently visible claims, including
    /// historical relationships. No profile, model, secret or query history.
    public func export(project: UUID? = nil) throws -> Data {
        try requireDesktop()
        return try withIndex { store, _, _ in
            let query = "SELECT body FROM facts" + (project == nil ? "" : " WHERE project=?") + " ORDER BY updated DESC,id"
            let encoder = Database.encoder()
            let decoder = JSONDecoder()
            var data = Data()
            try store.db.memoryQuery(query, project.map { [$0.uuidString] } ?? []) { row in
                try Task.checkCancellation()
                let item = try decoder.decode(MemoryFact.self, from: memoryData(row))
                data.append(try encoder.encode(item))
                data.append(10)
            }
            return data
        }
    }
}
