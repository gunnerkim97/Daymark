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
                          state.terms == MemoryCatalog.lexicalVersion, state.totals == MemoryCatalog.totalsVersion,
                          state.tagScreen == MemoryCatalog.tagScreenVersion,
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
    public func synchronize(rebuild: Bool = false,
                            progress: MemoryIndexProgress.Observer? = nil) throws -> MemorySyncReport {
        // This maintenance report contains metrics for the entire workspace.
        try requireDesktop()
        _ = try MemoryScope(database, access: access)
        let observer = progress.map { MemoryIndexReporter($0) }
        return try synchronize(catalog: MemoryCatalog(database), rebuild: rebuild, observer: observer)
    }

    private func synchronize(catalog: MemoryCatalog, rebuild: Bool,
                             observer: MemoryIndexReporter? = nil) throws -> MemorySyncReport {
        for _ in 0..<3 {
            observer?.begin()
            var truncate = false
            let (scan, report) = try catalog.db.transaction {
                try database.memoryRead {
                    let scope = try MemoryScope(database, access: access)
                    let scan = try MemoryScan(database, scope)
                    let saved = try catalog.state()
                    let earlier = try? catalog.index.stats()
                    let now = Date()
                    let upgradeTotals = saved?.totals != MemoryCatalog.totalsVersion
                    // Previous builds counted forgotten passages in a source's
                    // byte estimate. Reproject only affected old catalogs.
                    let needsFiltering = try upgradeTotals && saved != nil &&
                        database.all(MemoryResolution.self).contains { $0.choice == .forget }
                    let reset = try needsFiltering || rebuild || scan.requiresRebuild(from: saved?.scan, workspace: database)
                        || saved?.generation != earlier?.generation || earlier == nil
                    let updateTerms = !reset && saved?.terms != MemoryCatalog.lexicalVersion
                    let updateTags = !reset && saved?.tagScreen != MemoryCatalog.tagScreenVersion
                    if reset {
                        try catalog.wipe()
                        truncate = true
                    }
                    let previous = reset ? nil : saved?.scan
                    var sources = try scan.delta(from: previous, workspace: database, cache: catalog.db)
                    if !reset {
                        if updateTags {
                            try MemoryScreen.addChangedTags(in: database, scope: scope, to: &sources)
                        }
                        // A previously unowned note can acquire its owner
                        // without a change to the note's own bytes.
                        if scope.sourceKinds.contains(Note.kind) {
                            for key in sources where key.kind == ResearchQuestion.kind || key.kind == RoutineRun.kind {
                                guard let row = try database.memoryRow(key) else { continue }
                                let id = try key.kind == ResearchQuestion.kind ?
                                    row.decode(ResearchQuestion.self).synthesisID : row.decode(RoutineRun.self).noteID
                                if let id { sources.insert(MemorySourceKey(kind: Note.kind, id: id)) }
                            }
                        }
                        let direct = sources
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
                            if decision.choice == .forget {
                                truncate = true
                                let sql = "SELECT kind,record FROM catalog WHERE origin IN (SELECT origin FROM observations WHERE fact=?)"
                                try catalog.db.memoryQuery(sql, [decision.factID]) { value in
                                    guard let id = UUID(uuidString: memoryText(value, 1)) else { throw MemoryRetry.changed }
                                    sources.insert(MemorySourceKey(kind: memoryText(value), id: id))
                                }
                            }
                        }
                    }
                    var rules = try MemoryRules(database, store: catalog)
                    if !reset, scan.rules[MemoryOriginReview.kind] != previous?.rules[MemoryOriginReview.kind] {
                        // Source attribution changes how we rank an existing
                        // claim. Text, vectors, trust and identity stay intact.
                        let prior = previous?.rules[MemoryOriginReview.kind]?.latest ?? 0
                        try database.memoryQuery("SELECT json FROM records WHERE kind=? AND seq>?",
                                                 [MemoryOriginReview.kind, String(prior)]) { row in
                            let review = try Database.decoder().decode(MemoryOriginReview.self, from: memoryData(row))
                            guard !touched.contains(review.factID), var fact = try catalog.fact(review.factID) else { return }
                            let records = try catalog.read(MemoryObservation.self, "SELECT body FROM observations WHERE fact=?", [fact.id])
                            fact.origins = rules.summary(for: fact.id, rows: records)
                            try catalog.db.memoryQuery("UPDATE facts SET body=? WHERE id=?", [try catalog.json(fact), fact.id])
                        }
                    }
                    let owners = MemoryNoteOwners()
                    func project(_ keys: Set<MemorySourceKey>, initial: Bool = false,
                                 phase: MemoryIndexProgress.Phase = .records) throws {
                        if !keys.isEmpty { observer?.send(phase, total: keys.count) }
                        var finished = 0
                        for key in keys {
                            try Task.checkCancellation()
                            try catalog.replace(key, in: database, scope: scope, rules: rules, owners: owners,
                                                initial: initial, trackTotals: !reset && !upgradeTotals, affected: &touched)
                            finished += 1
                            observer?.send(phase, completed: finished, total: keys.count)
                        }
                    }
                    // The first pass after wipe cannot replace old rows. A
                    // second pass for changed aliases still needs to do so.
                    let bulk = reset && sources.count >= 8_192
                    if bulk { try catalog.deferLookupIndexes() }
                    try project(sources, initial: reset)
                    // Resolve rules only after all changed raw names are known.
                    // No intermediate state escapes this catalog transaction.
                    if !sources.isEmpty, !rules.involved.isEmpty {
                        observer?.send(.names)
                        let changed = try rules.refresh(in: catalog)
                        let users = try catalog.aliasSources(for: changed)
                        try project(users, phase: .names)
                        sources.formUnion(users)
                    }
                    if reset || upgradeTotals {
                        observer?.send(.totals)
                        try catalog.recountSources()
                    } else if !sources.isEmpty {
                        try catalog.db.memoryQuery("DELETE FROM sourceTotals WHERE sources=0")
                    }
                    var toAdd = [RustFact](), toRemove = [String]()
                    // Projection sends text only. Bound the batch by both size and
                    // count to avoid repeatedly remapping thousands of tiny frames.
                    var payloadBytes = 0
                    func submit() throws {
                        try catalog.index.apply(upsert: toAdd, remove: toRemove)
                        toAdd.removeAll(keepingCapacity: true)
                        toRemove.removeAll(keepingCapacity: true)
                        payloadBytes = 0
                    }
                    if !touched.isEmpty { observer?.send(.relationships, total: touched.count) }
                    var linked = 0
                    for id in touched.sorted() {
                        try Task.checkCancellation()
                        if let edge = try catalog.update(id, rules: rules, at: now, settings: scope.policy.embedding, initial: reset) {
                            // JSON escapes add at most six bytes per input byte.
                            // Leave space for keys and the final record below the
                            // 64 MiB wire limit. Vectors are submitted separately.
                            payloadBytes += edge.text.utf8.count + edge.predicate.utf8.count + edge.subject.utf8.count
                            payloadBytes += edge.id.utf8.count + edge.object.utf8.count + edge.project.utf8.count + 128
                            toAdd.append(edge)
                        } else {
                            if !reset { toRemove.append(id); truncate = true }
                        }
                        if toAdd.count + toRemove.count >= 8_192 || payloadBytes >= 4_194_304 { try submit() }
                        linked += 1
                        observer?.send(.relationships, completed: linked, total: touched.count)
                    }
                    try submit()
                    if !touched.isEmpty && !reset {
                        try catalog.db.memoryQuery("DELETE FROM embeddings WHERE NOT EXISTS (SELECT 1 FROM representations r WHERE r.key=embeddings.key)")
                    }
                    if bulk {
                        observer?.send(.lookups)
                        try catalog.restoreLookupIndexes()
                    }
                    // Reuse current postings or re-analyze older frames.
                    // Preserve embeddings and compatible receipts.
                    if updateTerms || truncate || touched.count >= 2_000 {
                        observer?.send(.compacting)
                        try catalog.index.compact()
                    }
                    observer?.send(.verifying)
                    let stats = try catalog.index.stats()
                    let next = try catalog.values("SELECT min(changeAt) FROM facts").first
                        .flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
                    if reset || updateTerms || updateTags || upgradeTotals || previous != scan || !touched.isEmpty {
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
            let saved = try database.get(MemoryPolicy.self, id: MemoryPolicy.singleton)
            if let saved, saved.revision != value.revision {
                throw DaymarkError("Memory settings changed in another window. Reopen them before saving.")
            }
            let old = Dictionary((saved?.approved ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            let additions = next.approved.filter { old[$0.id] != $0 }
            guard Set(next.approved.map(\.id)).count == next.approved.count else {
                throw DaymarkError("Review each source only once.")
            }
            next.revision = UUID()
            try database.save(next)
            // Check the prospective settings inside the same transaction.
            // Failure rolls back the grant and preserves the previous index.
            // Unchanged stale grants stay inert and can always be revoked.
            if !additions.isEmpty {
                let scope = try MemoryScope(database, access: .desktop)
                var reader = MemorySourceReader(workspace: database, scope: scope)
                for grant in additions {
                    guard try database.memoryPermission(for: grant.source) == grant else {
                        throw DaymarkError("The source or its project changed. Choose it again.")
                    }
                    if grant.source.kind == AgentRun.kind {
                        try reader.checkAssignment(grant.source)
                    } else if !scope.accepts(grant.source, provider: .diary, revision: grant.revision) {
                        throw DaymarkError("Enable selected diary entries before approving one.")
                    }
                }
            }
        }
        try clearIndex()
    }
}
