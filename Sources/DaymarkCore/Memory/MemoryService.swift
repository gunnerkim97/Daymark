import Foundation

public struct MemorySyncReport: Sendable, Equatable, Codable {
    public let changedSources: Int
    public let changedFacts: Int
    public let rebuilt: Bool
    public let pendingEmbeddings: Int
    public let index: MemoryIndexMetrics
}

enum MemoryRetry: LocalizedError {
    case changed
    var errorDescription: String? { "Memory sources changed. Refresh the selection before continuing." }
}

public struct MemoryService: Sendable {
    let database: Database
    let access: MemoryAccess

    public init(database: Database, access: MemoryAccess = .desktop) {
        self.database = database
        self.access = access
    }

    func requireDesktop() throws {
        guard access == .desktop else { throw DaymarkError("Review this action in the Memory window on your Mac.") }
    }

    func authorize(_ scan: MemoryScan) throws {
        try database.memoryRead {
            let scope = try MemoryScope(database, access: access)
            guard try MemoryScan(database, scope) == scan else { throw MemoryRetry.changed }
        }
    }

    /// Use one snapshot of source data and serialize all writers on the
    /// derived catalog. Readers can run concurrently under WAL. Validate the
    /// generation before serving hits, and recheck permissions at handoff.
    func withIndex<T>(write: Bool = false,
                      _ body: (MemoryCatalog, MemoryScope, MemoryScan) throws -> T) throws -> T {
        _ = try MemoryScope(database, access: access)
        let catalog = try MemoryCatalog(database)
        for _ in 0..<3 {
            let (scope, scan) = try database.memoryRead {
                let scope = try MemoryScope(database, access: access)
                return (scope, try MemoryScan(database, scope))
            }
            do {
                let read: () throws -> T = {
                    guard let state = try catalog.state(), state.scan == scan,
                          state.nextChange.map({ $0 > Date() }) ?? true,
                          try catalog.index.stats().generation == state.generation else { throw MemoryRetry.changed }
                    let result = try body(catalog, scope, scan)
                    if !write, try catalog.index.stats().generation != state.generation { throw MemoryRetry.changed }
                    try authorize(scan)
                    return result
                }
                return try write ? catalog.db.transaction(read) : catalog.db.memoryRead(read)
            } catch MemoryRetry.changed {
                _ = try synchronize(catalog: catalog, rebuild: false)
            }
        }
        throw DaymarkError("The memory sources changed while reading. Try again.")
    }

    @discardableResult
    public func synchronize(rebuild: Bool = false) throws -> MemorySyncReport {
        if rebuild { try requireDesktop() }
        _ = try MemoryScope(database, access: access)
        return try synchronize(catalog: MemoryCatalog(database), rebuild: rebuild)
    }

    private func synchronize(catalog: MemoryCatalog, rebuild: Bool) throws -> MemorySyncReport {
        for _ in 0..<3 {
            var truncate = false
            let (scan, report) = try catalog.db.transaction {
                try database.memoryRead {
                    let scope = try MemoryScope(database, access: access)
                    let scan = try MemoryScan(database, scope)
                    let saved = try catalog.state()
                    let earlier = try? catalog.index.stats()
                    let now = Date()
                    let reset = rebuild || scan.requiresRebuild(from: saved?.scan)
                        || saved?.generation != earlier?.generation || earlier == nil
                    if reset {
                        try catalog.wipe()
                        truncate = true
                    }
                    let previous = reset ? nil : saved?.scan
                    var sources = try scan.delta(from: previous, workspace: database, cache: catalog.db)
                    let direct = sources
                    if !reset {
                        for changed in direct {
                            let sql = "SELECT c.kind,c.record FROM dependencies d JOIN catalog c ON c.origin=d.origin WHERE d.target=?"
                            try catalog.db.memoryQuery(sql, [changed.key]) { row in
                                if let id = UUID(uuidString: memoryText(row, 1)) {
                                    sources.insert(MemorySourceKey(kind: memoryText(row), id: id))
                                }
                            }
                            if try catalog.count("SELECT 1 FROM catalog WHERE origin=?", [changed.key]) > 0 { truncate = true }
                        }
                    }
                    var touched = Set(try catalog.values("SELECT id FROM facts WHERE changeAt<=?", [String(now.timeIntervalSince1970)]))
                    if !reset, scan.rules[MemoryResolution.kind] != previous?.rules[MemoryResolution.kind] {
                        let prior = previous?.rules[MemoryResolution.kind]?.latest ?? 0
                        try database.memoryQuery("SELECT json FROM records WHERE kind=? AND seq>?",
                                                 [MemoryResolution.kind, String(prior)]) { row in
                            let decision = try Database.decoder().decode(MemoryResolution.self, from: memoryData(row))
                            touched.insert(decision.factID)
                            if decision.choice == .forget { truncate = true }
                        }
                    }
                    let rules = try MemoryRules(database)
                    for key in sources {
                        try Task.checkCancellation()
                        try catalog.replace(key, in: database, scope: scope, rules: rules, affected: &touched)
                    }
                    var toAdd = [RustFact](), toRemove = [String]()
                    func submit() throws {
                        try catalog.index.apply(upsert: toAdd, remove: toRemove)
                        toAdd.removeAll(keepingCapacity: true)
                        toRemove.removeAll(keepingCapacity: true)
                    }
                    for id in touched.sorted() {
                        try Task.checkCancellation()
                        if let edge = try catalog.update(id, rules: rules, at: now, settings: scope.policy.embedding) {
                            toAdd.append(edge)
                        } else {
                            toRemove.append(id)
                        }
                        if toAdd.count + toRemove.count >= 320 { try submit() }
                    }
                    try submit()
                    if !touched.isEmpty && !reset {
                        try catalog.db.memoryQuery("DELETE FROM embeddings WHERE NOT EXISTS (SELECT 1 FROM representations r WHERE r.key=embeddings.key)")
                    }
                    if reset || truncate || !toRemove.isEmpty || touched.count >= 2_000 {
                        try catalog.index.compact()
                    }
                    let stats = try catalog.index.stats()
                    let next = try catalog.values("SELECT min(changeAt) FROM facts").first
                        .flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
                    if reset || previous != scan || !touched.isEmpty {
                        try catalog.save(.init(scan: scan, generation: stats.generation, nextChange: next,
                                               synced: now, affected: sources.count, indexed: touched.count))
                    }
                    let waiting = try catalog.count("SELECT count(*) FROM facts WHERE pending=1")
                    return (scan, MemorySyncReport(changedSources: sources.count, changedFacts: touched.count,
                                                   rebuilt: reset, pendingEmbeddings: waiting, index: stats))
                }
            }
            if truncate { try catalog.flushDeleted() }
            do {
                try authorize(scan)
                return report
            } catch MemoryRetry.changed { continue }
        }
        throw DaymarkError("The workspace is changing quickly. Refresh memory again in a moment.")
    }

    /// Disable or revoke first. If interruption prevents a purge, the next
    /// read still fails closed or encounters a new policy fingerprint.
    public func clearIndex() throws {
        try requireDesktop()
        guard FileManager.default.fileExists(atPath: MemoryCatalog.directory(database).path) else { return }
        let catalog = try MemoryCatalog(database)
        try catalog.db.transaction { try catalog.wipe() }
        try catalog.flushDeleted()
    }

    public func configure(_ value: MemoryPolicy) throws {
        try requireDesktop()
        try value.embedding.validate()
        guard !value.indexOnLoopback || (value.embedding.isLoopback && value.embedding.service.credentialProfileID == nil) else {
            throw DaymarkError("Automatic server indexing needs a local loopback endpoint without saved credentials.")
        }
        try database.transaction {
            var next = value
            if let saved = try database.get(MemoryPolicy.self, id: MemoryPolicy.singleton), saved.revision != value.revision {
                throw DaymarkError("Memory settings changed in another window. Reopen them before saving.")
            }
            next.revision = UUID()
            try database.save(next)
        }
        try clearIndex()
    }
}
