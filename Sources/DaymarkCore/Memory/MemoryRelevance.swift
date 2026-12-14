import Foundation

/// Search can use a broad Rust candidate pool without spending the rest
/// of the context budget on weak neighbors of a shared task or project.
struct MemoryRelevance {
    private struct Endpoint: Hashable {
        let project: UUID?
        let id: String
    }

    let phrase: String
    static let maximumProximity = 1.28
    private let strongest: Double
    private let words: Set<Substring>
    private let code: Bool

    init(phrase: String, neighbors: [MemoryNeighbor]) {
        self.phrase = phrase
        strongest = neighbors.map(\.match.semantic).max() ?? 0
        words = Set(phrase.split { !$0.isLetter && !$0.isNumber })
        code = Self.isCode(phrase)
    }

    /// A single mixed letter/digit label with internal separators, e.g.
    /// BOX-18 or R_62. Dates and ordinary prose still use hybrid search.
    static func isCode(_ phrase: String) -> Bool {
        let parts = phrase.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "_" }
        return parts.count > 1 && parts.allSatisfy { !$0.isEmpty } &&
            phrase.allSatisfy(Self.codeCharacter) &&
            phrase.contains(where: \.isNumber) && phrase.contains(where: \.isLetter)
    }

    private static func codeCharacter(_ value: Character) -> Bool {
        // Keep an attached Korean particle outside an ASCII label.
        value.isASCII && (value.isLetter || value.isNumber || value == "-" || value == "_")
    }

    private func containsCode(_ fact: MemoryFact) -> Bool {
        // Recheck hits from every retrieval channel against readable text so
        // a shared prefix cannot turn a missing code into another label.
        MemoryKey.normalize(fact.readerText).split { !Self.codeCharacter($0) }.contains { $0 == phrase }
    }

    /// A question can name the merged subject and a relation, e.g.
    /// "what does … require?" and the claim "… requires …".
    func mentions(_ predicate: MemoryPredicate) -> Bool {
        predicate.rawValue.split(separator: "_").contains { word in
            word.count >= 4 && (words.contains(word) || (word.last == "s" && words.contains(word.dropLast())))
        }
    }

    /// Same local comparison for reranking and for deciding whether a
    /// semantic hit warrants further graph expansion.
    func proximity(_ hit: MemoryHit) -> Double {
        guard hit.semantic > 0 else { return 0 }
        return max(0, Self.maximumProximity - 18 * max(0, strongest - hit.semantic))
    }

    private static func endpoints(_ fact: MemoryFact) -> [Endpoint] {
        // Administrative links can answer direct questions. Following
        // them implicitly would connect every note on a shared task.
        if fact.method == .deterministic, let proof = fact.evidence.first,
           proof.location == "taskID" || proof.location == "projectID" { return [] }
        return [fact.subject, fact.object].compactMap {
            $0.kind == .value ? nil : Endpoint(project: fact.project, id: $0.id)
        }
    }

    private func indistinct(_ neighbors: [MemoryNeighbor], exact: Set<String>) -> Bool {
        // Without words or names, a crowded group of near-ties is weak
        // evidence. Count sources, so several fields of one note cannot
        // make a single strong match look ambiguous.
        guard strongest > 0, exact.isEmpty,
              !neighbors.contains(where: { $0.match.lexical > 0 }) else { return false }
        let scores = neighbors.filter { $0.match.semantic > 0 }
        let near = scores.filter { proximity($0.match) >= Self.maximumProximity / 2 }
        guard Set(near.compactMap { $0.fact.evidence.first?.source }).count >= 8 else { return false }
        // A group that separates from the rest can be a real cluster.
        return scores.filter { proximity($0.match) > 0 }.count * 2 >= scores.count
    }

    func select(_ neighbors: [MemoryNeighbor], for request: MemoryRequest,
                exact: Set<String>) -> (hits: [MemoryNeighbor], sessionTopic: Set<String>) {
        guard !phrase.isEmpty, request.seeds.isEmpty else { return (neighbors, []) }
        if code { return (neighbors.filter { containsCode($0.fact) }, []) }
        if request.session {
            guard !exact.isEmpty else { return (neighbors, []) }
        } else {
            guard request.task == nil, request.category == nil else { return (neighbors, []) }
            if indistinct(neighbors, exact: exact) { return ([], []) }
        }

        func root(_ hit: MemoryNeighbor, endpoints: [Endpoint]) -> Bool {
            let entities = [hit.fact.subject, hit.fact.object]
            if request.session {
                // Keep project history. A named topic and its connections
                // take precedence when present. The automatically selected
                // task or project and scalar values sit outside this test.
                return !endpoints.isEmpty && entities.contains {
                    $0.kind != .value && $0.kind != .project && $0.kind != .task && exact.contains($0.id)
                }
            }
            let names = entities.contains { exact.contains($0.id) }
            if names || hit.match.lexical > 0 { return true }
            return proximity(hit.match) > 0 && !endpoints.isEmpty
        }

        var allowed = Set<String>()
        var anchors = Set<Endpoint>()
        var fringe = [(String, [Endpoint])]()
        for hit in neighbors {
            let ends = Self.endpoints(hit.fact)
            if root(hit, endpoints: ends) {
                allowed.insert(hit.id)
                anchors.formUnion(ends)
            } else if hit.match.graph > 0 {
                fringe.append((hit.id, ends))
            }
        }
        // Rust may have started a walk at a weak vector-only hit. Verify
        // that every remaining link also has a supported path in this
        // authorized, current pool. Advance one layer at a time.
        for _ in 0..<request.hops {
            var next = Set<Endpoint>()
            for (id, ends) in fringe where !allowed.contains(id) && !anchors.isDisjoint(with: ends) {
                allowed.insert(id)
                next.formUnion(ends)
            }
            if next.isEmpty { break }
            anchors = next
        }
        if request.session { return (neighbors, allowed) }
        return (neighbors.filter { allowed.contains($0.id) }, [])
    }
}
