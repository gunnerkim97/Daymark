import Foundation

private extension MemoryRequest {
    func omits(_ fact: MemoryFact, project: UUID?) -> Bool {
        guard session else { return false }
        guard fact.trust != .proposal, fact.trust != .speculative else { return true }
        // Keep independently corroborated relationships. A previous
        // revision or a clipped attachment is not a duplicate.
        guard !attachedVersions.isEmpty, fact.evidenceCount == 1, let proof = fact.evidence.first else { return false }
        if attachedVersions[proof.source] == proof.revision {
            // The ordinary message includes the readable task and note text.
            // Keep other fields such as prerequisite titles and linked notes.
            let location = proof.location
            switch proof.source.kind {
            case WorkItem.kind:
                return ["title", "projectID", "day", "deadline"].contains(location) ||
                    location.hasPrefix("notes line ") || location.hasPrefix("steps[")
            case Note.kind:
                return location == "title" || location.hasPrefix("body line ") ||
                    (location == "taskID" && proof.quote == task?.uuidString)
            case AgentRun.kind:
                return location.hasPrefix("output line ") ||
                    (location.hasPrefix("summary line ") && attachedSummaries.contains(proof.source.id)) ||
                    (location == "taskID" && proof.quote == task?.uuidString)
            default: break
            }
        }
        // "Active" on the selected project adds no historical context.
        return proof.source.kind == Project.kind && proof.source.id == project && proof.location == "archived" &&
            fact.predicate.rawValue == "has_status" && fact.object.name == "Active"
    }

    /// A literal value or entire claim can stand on its own. A project,
    /// person or subject name is ambiguous and still benefits from history.
    func targetsValue(_ phrase: String, in hits: [MemoryNeighbor], project: UUID) -> Bool {
        guard phrase.split(whereSeparator: \.isWhitespace).count >= 2 else { return false }
        func names(_ entity: MemoryEntity) -> Bool {
            MemoryKey.normalize(entity.name) == phrase || entity.aliases.contains { MemoryKey.normalize($0) == phrase }
        }
        var found = false
        for hit in hits {
            let fact = hit.fact
            guard fact.trust.established else { continue }
            if names(fact.subject) { return false }
            let value = fact.object.kind == .concept || fact.object.kind == .value
            if !value && names(fact.object) { return false }
            guard !omits(fact, project: project) else { continue }
            if (value && MemoryKey.normalize(fact.object.name) == phrase) ||
                MemoryKey.normalize(fact.statement) == phrase { found = true }
        }
        return found
    }
}

extension MemoryCatalog {
    /// Resolve task membership before deciding whether an embedding query
    /// could leave the Mac. A missing project must never widen task scope.
    fileprivate func retrievalProject(for request: MemoryRequest, scope: MemoryScope) throws -> UUID? {
        let selected = try scope.selected(request.project)
        guard let task = request.task else { return selected }
        let key = MemorySourceKey(kind: WorkItem.kind, id: task)
        let sql = "SELECT project FROM catalog WHERE origin=? AND occurrences>0"
        guard let value = try values(sql, [key.key]).first, let project = UUID(uuidString: value),
              selected == nil || selected == project else {
            throw DaymarkError("Choose a task in a project allowed by the selected memory sources.")
        }
        return project
    }

    fileprivate func hasVectors(in project: UUID?) throws -> Bool {
        guard let project else { return try index.stats().vectors > 0 }
        let sql = """
            SELECT EXISTS (
                SELECT 1 FROM representations r JOIN facts f ON f.id = r.fact
                WHERE f.project = ? AND f.active = 1
            )
            """
        return try count(sql, [project.uuidString]) != 0
    }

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
                DELETE FROM impactReviews WHERE receipt NOT IN (SELECT id FROM receipts);
                """)
        }
    }

    func baseline(_ project: UUID?) throws -> Int {
        try MemoryContext.estimate(sourceTotals(project: project).bytes)
    }

    /// A broad handoff can recover one verified constraint and one completed
    /// event. Bound the look-back with the existing project/date index. Pull
    /// at most two fact bodies, even when the project has millions of rows.
    private func verifiedHistory(project: UUID) throws -> [MemoryFact] {
        let sql = """
            WITH recent AS (
                SELECT id,updated,category,predicate,trust,active,negated FROM facts
                WHERE project=? ORDER BY updated DESC,id LIMIT 256
            ), ranked AS (
                SELECT id,row_number() OVER (PARTITION BY category ORDER BY updated DESC,id) AS position
                FROM recent WHERE active=1 AND trust='confirmed' AND negated=0 AND (
                    (category='semantic' AND predicate IN (
                        'requires','requires_version','depends_on','needs','uses_storage','필요','요구'))
                    OR (category='episodic' AND predicate IN (
                        'completed','accomplished','delivered','finished','resolved','published','완료','발행','해결'))
                )
            )
            SELECT id FROM ranked WHERE position=1
            """
        return try facts(values(sql, [project.uuidString]), project: project)
    }

    /// Direct entity matches, hybrid candidates and explicit links are merged
    /// before trust, freshness and diversity can affect order.
    func candidates(for request: MemoryRequest, project: UUID?, task: String?, vector: [Float]?) throws -> [MemoryCandidate] {
        let exact = Set(try self.exact(request.query, project: project, phrases: true))
        var seeds = Set(request.seeds).union(exact)
        // A selected task is a traversal seed and already has its own
        // score. Count it as a named entity only if the query names it.
        if let task { seeds.insert(task) }
        if request.session, let project {
            seeds.insert(MemoryEntity.record(.project, "", project).id)
        }
        let query = MemoryKey.normalize(request.query)
        let width = min(250, max(36, request.limit * 4))
        var hits = try index.search(request.query, embedding: vector, seeds: Array(seeds.sorted().prefix(256)),
                                    project: project?.uuidString, hops: request.hops, limit: width)
        // Short child labels can fill the shortlist before a longer
        // passage containing their parent code. Supplement a full list
        // with one project-scoped lexical pass. Keep the original scores,
        // cap the union at the engine limit and resolve all IDs together.
        if hits.count == width, request.seeds.isEmpty, MemoryRelevance.isCode(query) {
            let bound = 500
            let extra = try index.search(request.query, project: project?.uuidString, hops: 0, limit: bound)
            let seen = Set(hits.map(\.id))
            hits += extra.lazy.filter { !seen.contains($0.id) }.prefix(bound - width)
        }
        var neighbors = try matched(hits, project: project)
        if request.session {
            // Recover earlier attempts even if the new task is paraphrased.
            // Only draw these priors from the selected project.
            if let project, !request.targetsValue(query, in: neighbors, project: project) {
                var seen = Set(neighbors.map(\.id))
                if request.budget != .compact, request.category == nil, request.limit > 2 {
                    for fact in try verifiedHistory(project: project) where seen.insert(fact.id).inserted {
                        let signal = MemoryHit(id: fact.id, score: 0.15, lexical: 0, semantic: 0, graph: 0, hops: 0)
                        neighbors.append(MemoryNeighbor(fact: fact, match: signal))
                    }
                }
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
        neighbors.removeAll { neighbor in
            !neighbor.fact.active(at: now) ||
                (request.category != nil && neighbor.fact.category != request.category) ||
                request.omits(neighbor.fact, project: project)
        }
        let relevance = MemoryRelevance(phrase: query, neighbors: neighbors)
        let selected = relevance.select(neighbors, for: request, exact: exact)
        var result = [MemoryCandidate]()
        for neighbor in selected.hits {
            let conflict = try conflicts(neighbor.fact)
            result.append(MemoryCandidate(neighbor, exact: exact, task: task, conflict: conflict, session: request.session, now: now,
                                          relevance: relevance, onTopic: selected.sessionTopic.contains(neighbor.id)))
        }
        return result
    }
}

extension MemoryService {
    public func retrieve(_ request: MemoryRequest, approveServerQuery: Bool = false,
                         expectedPolicy: UUID? = nil) async throws -> MemoryBriefing {
        try await retrieve(request, boundTo: nil, approveServerQuery: approveServerQuery, expectedPolicy: expectedPolicy)
    }

    func retrieve(_ request: MemoryRequest, boundTo: MemoryScan?, approveServerQuery: Bool = false,
                  expectedPolicy: UUID? = nil) async throws -> MemoryBriefing {
        try await rankMemory(request, boundTo: boundTo, approveServerQuery: approveServerQuery,
                             expectedPolicy: expectedPolicy).briefing
    }

    /// The desktop can compare two orderings of exactly the same eligible
    /// shortlist. The candidate set never crosses the public service boundary.
    func rankMemory(_ request: MemoryRequest, boundTo: MemoryScan?, approveServerQuery: Bool,
                    expectedPolicy: UUID?) async throws -> MemoryRankingSnapshot {
        let start = ProcessInfo.processInfo.systemUptime
        let byteLimit = request.contextByteLimit ?? 24_000
        guard (1...24_000).contains(byteLimit),
              !request.numberedCitations || (request.run == nil && access != .assistant) else {
            throw DaymarkError("Choose a 1–24,000 byte limit. Numbered citations require a stand-alone retrieval.")
        }
        guard request.query.utf8.count <= 4_096, request.seeds.count <= 64, (1...60).contains(request.limit),
              (0...4).contains(request.hops), !request.query.contains("\0"),
              !MemoryKey.clean(request.query).isEmpty || request.task != nil || !request.seeds.isEmpty ||
                (request.session && request.project != nil) else {
            throw DaymarkError("Use a query up to 4,096 bytes, 1–60 results and 0–4 hops, or select a task, project session or entity.")
        }
        let (scope, scan, project, hasVectors) = try withIndex { store, scope, scan in
            let project = try store.retrievalProject(for: request, scope: scope)
            let vectors = try !request.query.isEmpty && scope.policy.embedding.enabled && store.hasVectors(in: project)
            return (scope, scan, project, vectors)
        }
        if let boundTo, boundTo != scan { throw MemoryRetry.changed }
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
                    fallback = (error as? MemoryEmbeddingError)?.errorDescription
                        ?? (error as? LocalQwenError)?.errorDescription
                        ?? "The embedding model was unavailable"
                }
            }
        }
        try Task.checkCancellation()
        let result = try withIndex { store, current, currentScan -> MemoryRankingSnapshot in
            guard currentScan == scan, try store.retrievalProject(for: request, scope: current) == project else {
                throw DaymarkError("Memory changed during retrieval. Search again.")
            }
            let task = request.task.map { MemoryEntity.record(.task, "", $0).id }
            let candidates = try store.candidates(for: request, project: project, task: task, vector: vector)
            let priorities: MemoryPriorities?
            if request.session, let project, (scan.rules[MemoryPriorities.kind]?.count ?? 0) > 0 {
                priorities = try database.get(MemoryPriorities.self, id: project)
            } else { priorities = nil }
            let adjusted = try priorities?.adjust(candidates, project: project, scope: scan.scope) ?? candidates
            let budget = request.budget.rawValue
            let assembly = try MemoryContext.assemble(adjusted, limit: request.limit, budget: budget,
                                                      numbered: request.numberedCitations, byteLimit: byteLimit)
            let baseline = try store.baseline(project)
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000
            var receipt = MemoryReceipt(id: UUID(), run: request.run, project: project, date: Date(), session: request.session,
                                        model: vector != nil ? settings.displayName : nil, fallback: fallback,
                                        budget: budget, estimatedTokens: assembly.tokens, baselineTokens: baseline,
                                        milliseconds: elapsed, selections: assembly.selections)
            receipt.contextByteLimit = request.contextByteLimit
            receipt.numberedCitations = request.numberedCitations ? true : nil
            let state = try store.state()
            return MemoryRankingSnapshot(briefing: MemoryBriefing(receipt: receipt, facts: assembly.facts, context: assembly.context),
                                         candidates: candidates, scan: scan, priorities: priorities,
                                         generation: state?.generation, transition: state?.nextChange)
        }
        if request.recordReceipt {
            try withIndex(write: true) { store, _, current in
                guard current == scan else { throw DaymarkError("Memory changed during retrieval. Search again.") }
                try store.log(result.briefing.receipt)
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
        try checkReceipt(id, project: project).remaining
    }
}
