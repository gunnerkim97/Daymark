import Foundation

private extension MemoryExtraction.Suggestion {
    func entry(project: UUID?, run: UUID) throws -> MemoryEntry {
        let source = passage.observation
        return try MemoryEntry(subject: subject, predicate: predicate.rawValue, object: object,
                               category: category, projectID: project, starts: source.validFrom, ends: source.validUntil,
                               negated: negated, method: .model, runID: run, citation: source.evidence)
    }

    func proposed(_ rules: MemoryRules) -> MemoryObservation? {
        guard MemoryExtraction.issue(self) == nil else { return nil }
        let source = passage.observation
        let value = MemoryObservation(subject: .init(.concept, subject), predicate: .init(rawValue: predicate.rawValue),
            object: .init(.concept, object), project: source.project, category: category, evidence: source.evidence,
            validFrom: source.validFrom, validUntil: source.validUntil, negated: negated)
        return rules.adjusted(value)
    }
}

private extension MemoryExtraction.Reply {
    func checkRun(in database: Database) throws {
        guard let row = try database.memoryRow(.init(run)), row.sequence == runSequence,
              let recorded = try? row.decode(AgentRun.self), recorded == run,
              recorded.profileID == request.profile.id, recorded.memoryExtraction == true,
              recorded.status == .completed else { throw MemoryExtraction.changed }
    }
}

private extension MemoryObservation {
    func competes(with other: MemoryObservation) -> Bool {
        guard project == other.project, subject.id == other.subject.id, predicate == other.predicate else { return false }
        if object.id == other.object.id { return negated != other.negated }
        return predicate.unique && !negated && !other.negated
    }
}

private extension MemoryCatalog {
    func extractionMatch(_ endpoint: MemoryEntity, project: String) throws -> MemoryEntity? {
        let sql = """
            SELECT body FROM facts WHERE project=? AND active=1 AND (subject=? OR object=?)
            ORDER BY updated DESC,id LIMIT 1
            """
        guard let row = try read(MemoryFact.self, sql, [project, endpoint.id, endpoint.id]).first else { return nil }
        return row.subject.id == endpoint.id ? row.subject : row.object
    }

    func extractionConflicts(_ claim: MemoryObservation, project: String) throws -> [MemoryFact] {
        let sql = """
            SELECT body FROM facts WHERE project=? AND active=1 AND subject=? AND predicate=?
            AND ((object=? AND negated<>?) OR (exclusive=1 AND object<>? AND negated=0 AND ?='0'))
            ORDER BY updated DESC,id LIMIT 3
            """
        let sign = claim.negated ? "1" : "0"
        return try read(MemoryFact.self, sql, [project, claim.subject.id, claim.predicate.rawValue,
                                               claim.object.id, sign, claim.object.id, sign])
    }
}

extension MemoryService {
    public func reviewExtraction(_ reply: MemoryExtraction.Reply,
                                 edits: [MemoryExtraction.Suggestion]? = nil) throws -> MemoryExtraction.Review {
        try inspectExtraction(reply, edits: edits ?? reply.suggestions).0
    }

    private func inspectExtraction(_ reply: MemoryExtraction.Reply, edits: [MemoryExtraction.Suggestion])
        throws -> (MemoryExtraction.Review, MemoryScan) {
        try requireDesktop()
        let request = reply.request
        let anchor = request.anchor
        // A reviewer may change either endpoint, category, predicate and
        // polarity. Preserve the source, the selected excerpt and its version.
        guard edits.count == reply.suggestions.count, zip(edits, reply.suggestions).allSatisfy({ edit, original in
            edit.id == original.id && edit.passage == original.passage && edit.excerpt.utf8.elementsEqual(original.excerpt.utf8)
        }) else { throw MemoryExtraction.changed }

        return try withIndex { store, scope, scan in
            try request.checkDestination(database, scope, scan)
            try reply.checkRun(in: database)
            try store.checkExtractionAnchor(anchor)
            try store.checkExtractionPassages(request.passages, for: anchor)
            let rules = try MemoryRules(database, store: store)
            let proposed = edits.map { $0.proposed(rules) }
            var seen = Set<String>()
            var rows = [MemoryExtraction.Check]()
            for (edit, candidate) in zip(edits, proposed) {
                guard let candidate else {
                    rows.append(.init(suggestion: edit, subjectMatch: nil, objectMatch: nil, duplicate: false, supports: nil,
                                      conflicts: [], competingSuggestions: false, issue: MemoryExtraction.issue(edit), claimID: nil))
                    continue
                }
                let code = anchor.projectCode
                let id = candidate.factID
                let key = MemoryKey.make("x", id, candidate.evidence.source.key)
                // Never change the evidence revision of a reviewed claim or
                // resurrect a forgotten one. A different original source can
                // still support an unreviewed model proposal in a later run.
                let previous = try store.fact(id)
                let support = previous.flatMap { prior -> MemoryFact? in
                    guard prior.method == .model, prior.trust == .proposal, prior.active(at: Date()),
                          prior.category == candidate.category, rules.resolutions[id] == nil,
                          prior.evidenceCount == prior.evidence.count,
                          !prior.evidence.contains(where: { $0.source == candidate.evidence.source }) else { return nil }
                    return prior
                }
                let forgotten = rules.forgotSource(candidate)
                let duplicate = forgotten || (previous != nil && support == nil)
                    || rules.resolutions[id] != nil || !seen.insert(key).inserted
                let issue = candidate.subject.id == candidate.object.id
                    ? "Both names point to the same entity. Check the alias rules." : nil
                let other = proposed.contains { $0.map { candidate.competes(with: $0) } == true }
                rows.append(.init(suggestion: edit,
                    subjectMatch: try store.extractionMatch(candidate.subject, project: code),
                    objectMatch: try store.extractionMatch(candidate.object, project: code),
                    duplicate: duplicate, supports: support, conflicts: try store.extractionConflicts(candidate, project: code),
                    competingSuggestions: other, issue: issue, claimID: id))
            }
            return (.init(reply: reply, rows: rows), scan)
        }
    }

    /// Atomic across selected rows. The current projection, review results,
    /// source versions, agent ticket and connection must all still match.
    @discardableResult
    public func saveExtraction(_ review: MemoryExtraction.Review, keeping selected: Set<UUID>) throws -> [MemoryEntry] {
        try requireDesktop()
        let reply = review.reply
        let request = reply.request
        let (fresh, scan) = try inspectExtraction(reply, edits: review.rows.map(\.suggestion))
        guard fresh.rows == review.rows else {
            throw DaymarkError("Related claims changed. Check the suggestions again before saving.")
        }
        let chosen = fresh.rows.filter { selected.contains($0.id) }
        guard !chosen.isEmpty, chosen.count == selected.count, chosen.allSatisfy(\.eligible) else {
            throw DaymarkError("Choose a current suggestion without errors or duplicate evidence.")
        }
        guard !fresh.categoryConflict(keeping: selected) else {
            throw DaymarkError("Choose the same category for every source supporting one relationship.")
        }
        let entries = try chosen.map { try $0.suggestion.entry(project: request.anchor.project, run: reply.run.id) }
        try Task.checkCancellation()
        return try database.transaction {
            try request.authorize(database, scan: scan)
            try reply.checkRun(in: database)
            guard request.anchor.active(at: Date()) else { throw MemoryExtraction.changed }
            for entry in entries {
                try Task.checkCancellation()
                guard entry.ends.map({ $0 > Date() }) ?? true else { throw MemoryExtraction.changed }
                try add(entry)
            }
            return entries
        }
    }
}
