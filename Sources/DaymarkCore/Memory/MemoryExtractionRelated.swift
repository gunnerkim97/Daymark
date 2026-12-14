import Foundation

extension MemoryExtraction {
    public struct Related: Sendable, Identifiable {
        public enum Reason: String, Sendable, CaseIterable {
            case shared = "Shared entity"
            case connected = "Two links"
            case words = "Shared words"
            case meaning = "Vector match"
        }

        public let passage: Passage
        public let reasons: [Reason]
        public var id: String { passage.id }
    }
}

private struct ExtractionRanks {
    typealias Reason = MemoryExtraction.Related.Reason
    private var signals = [String: [Reason: Double]]()

    mutating func accept(_ factID: String, signal: Reason, rank: Int) {
        signals[factID, default: [:]][signal] = 1 / (20.0 + Double(rank))
    }

    func reasons(_ id: String) -> [Reason] {
        Reason.allCases.filter { signals[id]?[$0] != nil }
    }

    var ordered: [String] {
        let scores = signals.mapValues { values in Reason.allCases.reduce(0.0) { $0 + (values[$1] ?? 0) } }
        return scores.keys.sorted { left, right in
            let a = scores[left] ?? 0, b = scores[right] ?? 0
            return a == b ? left < right : a > b
        }
    }
}

private extension MemoryCatalog {
    private static func extractionWords(_ value: String) -> [String] {
        let ignored: Set<String> = [
            "the", "and", "for", "with", "was", "are", "from", "that", "this", "has", "have",
            "had", "will", "its", "one", "they", "uses", "were", "can", "would", "their", "not"
        ]
        return MemoryKey.normalize(value).split { !$0.isLetter && !$0.isNumber }
            .lazy.filter { $0.count >= 3 || ($0.count >= 2 && !$0.utf8.allSatisfy { $0 < 128 }) }
            .map(String.init).filter { !ignored.contains($0) }.prefix(32).map { $0 }
    }

    /// An empty Rust scope means the entire authorized corpus. When a Mac
    /// has both assigned and unassigned sources, walk only unassigned rows
    /// for this picker. No other project's ranks can affect these choices.
    func unassignedRanks(text: String, seeds: [String]) throws -> ExtractionRanks {
        var result = ExtractionRanks()
        let names = Array(MemoryKey.normalize(text).split { !$0.isNumber && !$0.isLetter }.prefix(32))
        var terms = Set<String>()
        for start in names.indices {
            for end in (start + 1)...min(names.count, start + 4) {
                let term = names[start..<end].joined(separator: " ")
                if term.count > 1 { terms.insert(term) }
            }
        }
        var frontier = Set(seeds)
        if !terms.isEmpty {
            let arguments = terms.map { _ in "?" }.joined(separator: ",")
            frontier.formUnion(try values("""
                SELECT DISTINCT entity FROM names WHERE spelling IN (\(arguments)) AND project=''
                ORDER BY entity LIMIT 32
                """, Array(terms)))
        }
        var visited = Set<String>()
        var reached = Set<String>()
        for depth in 1...2 where !frontier.isEmpty {
            let ids = Array(frontier.sorted().prefix(40))
            visited.formUnion(ids)
            let args = ids.map { _ in "?" }.joined(separator: ",")
            let edges = try read(MemoryFact.self, """
                SELECT body FROM facts WHERE active=1 AND project='' AND
                (subject IN (\(args)) OR object IN (\(args))) ORDER BY updated DESC,id LIMIT 64
                """, ids + ids)
            frontier = []
            for (rank, edge) in edges.enumerated() where reached.insert(edge.id).inserted {
                result.accept(edge.id, signal: depth == 1 ? .shared : .connected, rank: rank)
                for item in [edge.subject, edge.object] where item.kind != .value && !visited.contains(item.id) {
                    frontier.insert(item.id)
                }
            }
        }
        let wanted = Set(Self.extractionWords(text))
        if !wanted.isEmpty {
            try Task.checkCancellation()
            // Bounded recent-word fallback when a Rust wildcard would
            // include other projects. Do not build a second text index.
            let recent = try read(MemoryFact.self, """
                SELECT body FROM facts WHERE project='' AND active=1 AND predicate='records'
                ORDER BY updated DESC,id LIMIT 180
                """)
            let matches = recent.compactMap { row -> (String, Int)? in
                let words = Self.extractionWords(row.evidence.first?.quote ?? "")
                let count = wanted.intersection(words).count
                return count > 0 ? (row.id, count) : nil
            }.sorted { left, right in
                left.1 != right.1 ? left.1 > right.1 : left.0 < right.0
            }
            for (rank, match) in matches.prefix(40).enumerated() {
                result.accept(match.0, signal: .words, rank: rank)
            }
        }
        return result
    }

    func extractionRanks(_ fact: MemoryFact) throws -> ExtractionRanks {
        let text = fact.evidence.first?.quote ?? fact.statement
        var seeds = [fact.subject, fact.object].filter { $0.kind != .value }.map(\.id)
        if fact.project == nil, try count("SELECT 1 FROM facts WHERE project>'' AND active=1 LIMIT 1") == 1 {
            return try unassignedRanks(text: text, seeds: seeds)
        }
        let scope = fact.project?.uuidString
        seeds += try exact(text, project: fact.project, phrases: true)
        var result = ExtractionRanks()
        let links = try index.search("", seeds: seeds, project: scope, hops: 2, limit: 64)
        for (rank, hit) in links.enumerated() {
            result.accept(hit.id, signal: hit.hops <= 1 ? .shared : .connected, rank: rank)
        }
        try Task.checkCancellation()
        let query = Self.extractionWords(text).joined(separator: " ")
        if !query.isEmpty {
            let words = try index.search(query, project: scope, hops: 0, limit: 40)
            for (rank, hit) in words.enumerated() where hit.lexical > 0 {
                result.accept(hit.id, signal: .words, rank: rank)
            }
        }
        try Task.checkCancellation()
        let similar = try index.neighbors(fact.id, project: scope, limit: 32)
        for (rank, hit) in similar.enumerated() where hit.semantic > 0 {
            result.accept(hit.id, signal: .meaning, rank: rank)
        }
        return result
    }

    /// Locate a current, original passage. An inferred relationship can
    /// match only through the literal text from which it was extracted.
    func extractionPassage(_ proof: MemoryEvidence, for fact: MemoryFact) throws -> MemoryExtraction.Passage? {
        let sql = """
            SELECT o.body FROM observations o JOIN facts f ON f.id=o.fact JOIN catalog c ON c.origin=o.origin
            WHERE o.origin=? AND c.revision=? AND f.project=? AND \(Self.extractable)
            """
        var args = [proof.source.key, proof.revision, fact.projectCode]
        let byQuote = [.pattern, .model].contains(proof.method)
        let filter = byQuote ? " AND json_extract(o.body,'$.evidence.quote')=? AND json_extract(o.body,'$.evidence.location')=?"
                             : " AND o.fact=?"
        args += byQuote ? [proof.quote, proof.location] : [fact.id]
        guard let item = try read(MemoryObservation.self, sql + filter + " LIMIT 1", args).first else { return nil }
        let passage = MemoryExtraction.Passage(observation: item)
        guard passage.selectable, passage.evidence.source == proof.source,
              passage.evidence.quote.utf8.elementsEqual(proof.quote.utf8) else { return nil }
        return passage
    }
}

extension MemoryService {
    /// Optional local leads for corroboration. Reuse only stored vectors.
    /// This command neither requests an embedding nor records a briefing.
    public func relatedExtractionPassages(for anchor: MemoryFact) throws -> [MemoryExtraction.Related] {
        try requireDesktop()
        return try withIndex { store, scope, _ in
            try MemoryExtraction.checkAccess(scope)
            try store.checkExtractionAnchor(anchor)
            let ranks = try store.extractionRanks(anchor)
            var used = Set(anchor.evidence.map(\.source))
            var result = [MemoryExtraction.Related]()
            for row in try store.facts(ranks.ordered, project: anchor.project)
            where row.project == anchor.project && row.active(at: Date()) && row.id != anchor.id {
                try Task.checkCancellation()
                for proof in row.evidence where proof.source.kind != MemoryEntry.kind && !used.contains(proof.source) {
                    guard let passage = try store.extractionPassage(proof, for: row) else { continue }
                    result.append(.init(passage: passage, reasons: ranks.reasons(row.id)))
                    used.insert(proof.source)
                    if result.count == 12 { return result }
                }
            }
            return result
        }
    }
}
