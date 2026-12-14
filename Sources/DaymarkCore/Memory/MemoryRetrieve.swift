import Foundation

extension MemoryCatalog {
    func log(_ receipt: MemoryReceipt) throws {
        let id = receipt.id.uuidString
        try db.memoryQuery("INSERT INTO receipts VALUES (?,?,?,?,?)",
                           [id, receipt.project?.uuidString ?? "", receipt.run?.uuidString ?? "",
                            String(receipt.date.timeIntervalSince1970), json(receipt)])
        for item in receipt.selections {
            try db.memoryQuery("INSERT OR IGNORE INTO retrieved VALUES (?,?)", [id, item.id])
        }
        if try count("SELECT count(*) FROM receipts") > 1_000 {
            try db.memorySchema("""
                DELETE FROM receipts WHERE id IN (SELECT id FROM receipts ORDER BY time DESC LIMIT -1 OFFSET 1000);
                DELETE FROM retrieved WHERE receipt NOT IN (SELECT id FROM receipts);
                """)
        }
    }

    func baseline(_ project: UUID?) throws -> Int {
        var sql = "SELECT coalesce(sum(sourceBytes),0) FROM catalog"
        if project != nil { sql += " WHERE project=?" }
        return try MemoryContext.estimate(count(sql, project.map { [$0.uuidString] } ?? []))
    }

    /// Direct entity matches, hybrid candidates and explicit links are merged
    /// before trust, freshness and diversity can affect order.
    func candidates(for request: MemoryRequest, project: UUID?, task: String?, vector: [Float]?) throws -> [MemoryCandidate] {
        var exact = Set(try self.exact(request.query, project: project, phrases: true))
        var seeds = Set(request.seeds).union(exact)
        if let task { seeds.insert(task); exact.insert(task) }
        if request.session, let project {
            seeds.insert(MemoryEntity.record(.project, "", project).id)
        }
        let hits = try index.search(request.query, embedding: vector, seeds: Array(seeds.sorted().prefix(256)),
                                    project: project?.uuidString, hops: request.hops, limit: min(250, max(36, request.limit * 4)))
        var neighbors = try matched(hits, project: project)
        if request.session {
            // Recover earlier attempts even if the new task is paraphrased.
            // Only draw these priors from the selected project.
            if let project {
                var seen = Set(neighbors.map(\.id))
                for category in [MemoryClass.preference, .decision, .negative, .prospective, .procedural] {
                    let sql = """
                        SELECT body FROM facts WHERE project=? AND category=? AND active=1
                        AND trust NOT IN ('proposal','speculative') ORDER BY updated DESC,id LIMIT 3
                        """
                    for fact in try read(MemoryFact.self, sql, [project.uuidString, category.rawValue]) where seen.insert(fact.id).inserted {
                        let signal = MemoryHit(id: fact.id, score: 0.52, lexical: 0, semantic: 0, graph: 0, hops: 0)
                        neighbors.append(MemoryNeighbor(fact: fact, match: signal))
                    }
                }
            }
        }
        let now = Date()
        let strongest = neighbors.map(\.match.semantic).max() ?? 0
        let query = MemoryKey.normalize(request.query)
        var result = [MemoryCandidate]()
        for neighbor in neighbors {
            if let category = request.category, neighbor.fact.category != category { continue }
            if request.session && [.speculative, .proposal].contains(neighbor.fact.trust) { continue }
            let conflict = try conflicts(neighbor.fact)
            result.append(MemoryCandidate(neighbor, exact: exact, task: task, conflict: conflict, session: request.session, now: now,
                                          query: query, strongest: strongest))
        }
        return result
    }
}

extension MemoryService {
    public func retrieve(_ request: MemoryRequest, approveServerQuery: Bool = false,
                         expectedPolicy: UUID? = nil) async throws -> MemoryBriefing {
        let start = ProcessInfo.processInfo.systemUptime
        guard request.query.utf8.count <= 4_096, request.seeds.count <= 64, (1...60).contains(request.limit),
              (0...4).contains(request.hops), !request.query.contains("\0"),
              !MemoryKey.clean(request.query).isEmpty || request.task != nil || !request.seeds.isEmpty ||
                (request.session && request.project != nil) else {
            throw DaymarkError("Use a query up to 4,096 bytes, 1–60 results and 0–4 hops, or select a task, project session or entity.")
        }
        let (scope, scan, hasVectors) = try withIndex { store, scope, scan in
            _ = try scope.selected(request.project)
            return (scope, scan, try store.index.stats().vectors > 0)
        }
        if let expectedPolicy, scope.policy.revision != expectedPolicy {
            throw DaymarkError("The destination or source permissions changed. Review them before searching again.")
        }
        let settings = scope.policy.embedding
        var vector: [Float]?
        var fallback: String?
        if !request.query.isEmpty && settings.enabled {
            if !hasVectors {
                fallback = "No indexed vectors yet"
            } else if !settings.accepts(request.query) {
                fallback = "The selected model does not support this query language"
            } else if settings.usesNetwork && !(request.allowLocalServer && scope.policy.indexOnLoopback && settings.isLoopback && settings.service.credentialProfileID == nil)
                        && !(access == .desktop && approveServerQuery) {
                fallback = "The query stayed on this Mac"
            } else if settings.usesNetwork && !MemoryScreen.allowed(request.query) {
                fallback = "A possible credential prevented an embedding request"
            } else {
                do {
                    try checkEmbedding(settings, against: scan)
                    vector = try await MemoryEmbedder(settings: settings).embed([request.query], use: .query).first
                } catch is CancellationError { throw CancellationError() }
                catch {
                    fallback = (error as? MemoryEmbeddingError)?.errorDescription ?? "The embedding model was unavailable"
                }
            }
        }
        try Task.checkCancellation()
        let result = try withIndex { store, current, currentScan -> MemoryBriefing in
            guard currentScan == scan else { throw DaymarkError("Memory changed during retrieval. Search again.") }
            var project = try current.selected(request.project)
            var task: String?
            if let id = request.task {
                let key = MemorySourceKey(kind: WorkItem.kind, id: id)
                let sql = "SELECT project FROM catalog WHERE origin=? AND occurrences>0"
                guard let value = try store.values(sql, [key.key]).first, project == nil || project?.uuidString == value else {
                    throw DaymarkError("That task is outside the selected memory sources or project.")
                }
                project = UUID(uuidString: value)
                task = MemoryEntity.record(.task, "", id).id
            }
            let candidates = try store.candidates(for: request, project: project, task: task, vector: vector)
            let budget = request.budget.rawValue
            let assembly = try MemoryContext.assemble(candidates, limit: request.limit, budget: budget)
            let baseline = try store.baseline(project)
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000
            let receipt = MemoryReceipt(id: UUID(), run: request.run, project: project, date: Date(), session: request.session,
                                        model: vector != nil ? settings.displayName : nil, fallback: fallback,
                                        budget: budget, estimatedTokens: assembly.tokens, baselineTokens: baseline,
                                        milliseconds: elapsed, selections: assembly.selections)
            return MemoryBriefing(receipt: receipt, facts: assembly.facts, context: assembly.context)
        }
        if request.recordReceipt {
            try withIndex(write: true) { store, _, current in
                guard current == scan else { throw DaymarkError("Memory changed during retrieval. Search again.") }
                try store.log(result.receipt)
            }
        }
        return result
    }

    public func receipts(project: UUID? = nil, run: UUID? = nil, limit: Int = 20, offset: Int = 0) throws -> [MemoryReceipt] {
        try withIndex { store, scope, _ in
            var sql = "SELECT body FROM receipts WHERE 1=1"
            var params = [String]()
            if let project = try scope.selected(project) { sql += " AND project=?"; params.append(project.uuidString) }
            if let run { sql += " AND run=?"; params.append(run.uuidString) }
            params += [String(max(1, min(100, limit))), String(max(0, offset))]
            return try store.read(MemoryReceipt.self, sql + " ORDER BY time DESC LIMIT ? OFFSET ?", params)
        }
    }

    /// Receipts retain ranking signals and versions, never query prose or
    /// source text. Old evidence is not recreated from a newer source.
    public func explain(_ id: UUID, project: UUID? = nil) throws -> MemoryBriefing {
        try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            guard let receipt = try store.read(MemoryReceipt.self, "SELECT body FROM receipts WHERE id=?", [id.uuidString]).first,
                  project == nil || receipt.project == project else {
                throw DaymarkError("This receipt is unavailable.")
            }
            var facts = [MemoryFact]()
            var lines = [String]()
            for choice in receipt.selections {
                guard let fact = try store.fact(choice.id, project: receipt.project), fact.revision == choice.revision else { continue }
                facts.append(fact)
                lines.append(try MemoryContext.line(fact, choice))
            }
            let text = lines.isEmpty ? "" : ([MemoryContext.preamble] + lines).joined(separator: "\n")
            return MemoryBriefing(receipt: receipt, facts: facts, context: text)
        }
    }
}
