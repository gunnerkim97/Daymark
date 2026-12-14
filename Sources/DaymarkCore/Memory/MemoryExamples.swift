import Foundation

struct RustExampleList: Decodable, Sendable {
    struct Candidate: Decodable, Sendable {
        let id: String
        let scores: [[Double]]
    }
    let agreement: Double?
    let candidates: [Candidate]
}

/// Compare the same text field for each example and suggestion. Similarity
/// is a navigation aid. It cannot change graph edges, claims or trust.
public struct MemoryExamples: Sendable {
    public enum Emphasis: String, CaseIterable, Sendable {
        case nearest, balanced, distinct
        public var weight: Double {
            switch self {
            case .nearest: 0
            case .balanced: 0.5
            case .distinct: 1
            }
        }
    }

    public struct Match: Identifiable, Sendable {
        public let fact: MemoryFact
        public let toward: Double
        public let away: Double
        public let separate: Bool
        public let disputed: Bool
        public var id: String { fact.id }
        public func score(_ mode: Emphasis) -> Double { toward - mode.weight * away }
    }

    public let a: MemoryFact
    public let b: MemoryFact
    public let field: MemoryTopicField
    public let agreement: Double
    public let model: String
    public let candidates: Int
    public let matches: [Match]
    public let transition: Date?

    public func ranked(_ mode: Emphasis, differentSources: Bool = false) -> [Match] {
        matches.filter { !differentSources || $0.separate }.sorted { left, right in
            let x = left.score(mode), y = right.score(mode)
            if x != y { return x > y }
            if left.toward != right.toward { return left.toward > right.toward }
            return left.id < right.id
        }
    }
}

extension MemoryCatalog {
    func exampleField(_ fact: MemoryFact, _ field: MemoryTopicField,
                      settings: MemoryEmbeddingSettings) throws -> RustMapField? {
        guard let text = field.excerpt(fact), settings.accepts(text) else { return nil }
        let key = MemoryKey.make("v", settings.identity, text)
        guard let slot = try values("SELECT slot FROM representations WHERE fact=? AND key=?",
                                    [fact.id, key]).first.flatMap(Int.init) else { return nil }
        return RustMapField(id: fact.id, slot: slot)
    }

    /// Check every origin, including observations beyond a 12-source preview.
    /// An outcome copied from a linked source can have a second origin key.
    func exampleOrigins(_ id: String) throws -> Set<String> {
        let sql = """
            SELECT DISTINCT origin, json_extract(body,'$.evidence.source.kind'),
                   json_extract(body,'$.evidence.source.id') FROM observations WHERE fact=?
            """
        var keys = Set<String>()
        try db.memoryQuery(sql, [id]) { row in
            keys.insert(memoryText(row))
            guard let uuid = UUID(uuidString: memoryText(row, 2)) else { throw MemoryRetry.changed }
            keys.insert(MemorySourceKey(kind: memoryText(row, 1), id: uuid).key)
        }
        return keys
    }
}

extension MemoryService {
    public func matchExamples(toward a: String, away b: String, project: UUID? = nil,
                              field: MemoryTopicField = .passage) throws -> MemoryExamples {
        guard a != b else { throw DaymarkError("Choose two different claims.") }
        return try withIndex { catalog, scope, _ in
            let selected = try scope.selected(project)
            let config = scope.policy.embedding
            guard config.enabled else { throw DaymarkError("Choose an embedding model and index both examples.") }
            let now = Date()
            let error = DaymarkError("One example is unavailable or has no vector for this text. Select two current indexed examples.")
            guard let first = try catalog.fact(a, project: selected),
                  let second = try catalog.fact(b, project: selected),
                  first.active(at: now), second.active(at: now),
                  let target = try catalog.exampleField(first, field, settings: config),
                  let other = try catalog.exampleField(second, field, settings: config) else { throw error }
            let response = try catalog.index.examples(toward: target, away: other, project: selected?.uuidString)
            guard let agreement = response.agreement, (-1...1).contains(agreement) else { throw error }
            let ids = response.candidates.map(\.id)
            guard ids.count <= 202, Set(ids).count == ids.count, !ids.contains(a), !ids.contains(b) else {
                throw MemoryEngineFault.interrupted
            }
            let all = try catalog.facts(ids, project: selected)
            guard all.map(\.id) == ids else { throw MemoryRetry.changed }
            let firstKeys = try catalog.exampleOrigins(a), secondKeys = try catalog.exampleOrigins(b)
            guard !firstKeys.isEmpty, !secondKeys.isEmpty else { throw MemoryRetry.changed }
            let origins = firstKeys.union(secondKeys)
            var matches = [MemoryExamples.Match]()
            let time = Date()
            for (candidate, fact) in zip(response.candidates, all) {
                try Task.checkCancellation()
                guard fact.active(at: time),
                      let phrase = try catalog.exampleField(fact, field, settings: config) else { continue }
                guard (1...5).contains(candidate.scores.count), candidate.scores.indices.contains(phrase.slot) else {
                    throw MemoryEngineFault.interrupted
                }
                let pair = candidate.scores[phrase.slot]
                guard pair.count == 2, pair.allSatisfy({ (-1...1).contains($0) }) else {
                    throw MemoryEngineFault.interrupted
                }
                guard pair[0] > 0 else { continue }
                let keys = try catalog.exampleOrigins(fact.id)
                matches.append(.init(fact: fact, toward: pair[0], away: pair[1],
                                     separate: !keys.isEmpty && keys.isDisjoint(with: origins),
                                     disputed: try catalog.conflicts(fact)))
            }
            let transition = try catalog.state()?.nextChange
            guard transition.map({ $0 > Date() }) ?? true else { throw MemoryRetry.changed }
            return MemoryExamples(a: first, b: second, field: field, agreement: agreement, model: config.displayName,
                                  candidates: ids.count, matches: matches, transition: transition)
        }
    }
}
