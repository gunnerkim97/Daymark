import Foundation

/// Authored decisions use only the claim key and revision-bound passage keys.
/// A record title, excerpt or author is never copied into this rule.
struct MemoryOriginReview: Record {
    static let kind = "memoryOriginReview"
    let id: UUID
    let version: UUID
    let factID: String
    let choices: [String: MemoryOrigins.Choice]
}

public struct MemoryOriginSummary: Codable, Equatable, Sendable {
    public let firsthand: Int
    public let traced: Int
    public let unresolved: Int
}

public struct MemoryOrigins: Equatable, Sendable {
    public enum Choice: Equatable, Codable, Sendable {
        case firsthand
        case copied([String])
    }

    public static let limit = 256
    public let fact: MemoryFact
    public let passages: [MemoryEvidence]
    private let byID: [String: MemoryEvidence]
    public private(set) var choices: [String: Choice]
    let rowID: UUID?
    let revision: UUID?

    init(fact: MemoryFact, passages: [MemoryEvidence], review: MemoryOriginReview?) {
        self.fact = fact
        self.passages = passages
        self.byID = Dictionary(uniqueKeysWithValues: passages.map { ($0.id, $0) })
        choices = Self.visible(review?.choices ?? [:], passages)
        rowID = review?.id
        revision = review?.version
    }

    /// If even one parent was hidden or revised, the relationship is unknown.
    /// Do not retain a visible subset of a formerly more specific assertion.
    private static func visible(_ choices: [String: Choice], _ passages: [MemoryEvidence]) -> [String: Choice] {
        let ids = Set(passages.map(\.id))
        return choices.filter { key, link in
            guard ids.contains(key) else { return false }
            guard case let .copied(parents) = link else { return true }
            return !parents.isEmpty && parents.count <= 4 && Set(parents).count == parents.count &&
                parents.allSatisfy { $0 != key && ids.contains($0) }
        }
    }

    public func passage(_ id: String) -> MemoryEvidence? { byID[id] }

    /// Matching words are a lead for review. They don't establish authorship.
    public func matching(_ id: String) -> [MemoryEvidence] {
        guard let proof = passage(id) else { return [] }
        return passages.filter { $0.source != proof.source && $0.quote.utf8.elementsEqual(proof.quote.utf8) }
    }

    public mutating func mark(_ id: String, as choice: Choice?) throws {
        guard passage(id) != nil else { throw MemoryOrigins.changed }
        if case .copied(let parents) = choice {
            guard !parents.isEmpty, parents.count <= 4, Set(parents).count == parents.count,
                  parents.allSatisfy({ passage($0) != nil }) else {
                throw DaymarkError("Choose one to four different passages that this record used.")
            }
            var seen = Set<String>()
            var todo = parents
            while let next = todo.popLast() {
                guard next != id else { throw DaymarkError("This would create a circle. Choose a different original.") }
                if seen.insert(next).inserted, case .copied(let earlier) = choices[next] { todo += earlier }
            }
            choices[id] = .copied(parents.sorted())
        } else { choices[id] = choice }
    }

    /// Display one root per source record, even if a document repeats the same
    /// claim in multiple paragraphs. A missing link means the path is unresolved.
    public func roots(of id: String) -> [MemoryEvidence]? {
        var memo = [String: Set<String>]()
        guard let roots = Self.resolve(id, choices, stack: [], memo: &memo) else { return nil }
        var seen = Set<MemorySourceKey>()
        return roots.sorted().compactMap { byID[$0] }.filter { seen.insert($0.source).inserted }
    }

    private static func resolve(_ id: String, _ choices: [String: Choice], stack: Set<String>,
                                memo: inout [String: Set<String>]) -> Set<String>? {
        if let result = memo[id] { return result.isEmpty ? nil : result }
        guard !stack.contains(id), stack.count < limit, let link = choices[id] else { return nil }
        switch link {
        case .firsthand:
            memo[id] = [id]
            return [id]
        case .copied(let parents):
            var roots = Set<String>()
            let active = stack.union([id])
            for parent in parents {
                guard let ancestors = resolve(parent, choices, stack: active, memo: &memo) else {
                    memo[id] = []
                    return nil
                }
                roots.formUnion(ancestors)
            }
            memo[id] = roots
            return roots
        }
    }

    static func compute(_ passages: [MemoryEvidence], choices saved: [String: Choice]) -> MemoryOriginSummary {
        let choices = visible(saved, passages)
        var memo = [String: Set<String>]()
        var known = Set<MemorySourceKey>()
        var unknown = Set<MemorySourceKey>()
        var original = Set<MemorySourceKey>()
        for passage in passages {
            let id = passage.id
            if case .firsthand = choices[id] { original.insert(passage.source) }
            if resolve(id, choices, stack: [], memo: &memo) != nil { known.insert(passage.source) }
            else { unknown.insert(passage.source) }
        }
        return MemoryOriginSummary(firsthand: original.count, traced: known.subtracting(unknown).count, unresolved: unknown.count)
    }

    public var summary: MemoryOriginSummary { Self.compute(passages, choices: choices) }

    static var changed: DaymarkError {
        DaymarkError("The passages or their origin labels changed. Reopen this claim before continuing.")
    }
}

extension MemoryRules {
    static func originPassages(_ rows: [MemoryObservation]) -> [MemoryEvidence]? {
        var ids = Set<String>()
        var evidence = [MemoryEvidence]()
        for row in rows where ids.insert(row.evidence.id).inserted {
            guard evidence.count < MemoryOrigins.limit else { return nil }
            evidence.append(row.evidence)
        }
        return evidence.sorted { a, b in
            if a.recordedAt != b.recordedAt { return a.recordedAt < b.recordedAt }
            return a.id < b.id
        }
    }

    func summary(for id: String, rows: [MemoryObservation]) -> MemoryOriginSummary? {
        guard let review = originReviews[id], !review.choices.isEmpty,
              let passages = Self.originPassages(rows) else { return nil }
        let summary = MemoryOrigins.compute(passages, choices: review.choices)
        // A set of invalidated decisions must render like an untouched claim.
        return summary.firsthand == 0 && summary.traced == 0 ? nil : summary
    }
}

extension MemoryCatalog {
    func readOrigins(_ fact: MemoryFact, workspace: Database) throws -> MemoryOrigins {
        guard fact.active(at: Date()), try self.fact(fact.id) == fact else { throw MemoryOrigins.changed }
        let rows = try read(MemoryObservation.self, "SELECT body FROM observations WHERE fact=?", [fact.id])
        guard let passages = MemoryRules.originPassages(rows) else {
            throw DaymarkError("This claim has more than 256 passages. Use its evidence list to inspect them individually.")
        }
        let review = try workspace.all(MemoryOriginReview.self).first { $0.factID == fact.id }
        return MemoryOrigins(fact: fact, passages: passages, review: review)
    }
}

extension MemoryService {
    public func sourceOrigins(_ fact: MemoryFact) throws -> MemoryOrigins {
        try requireDesktop()
        return try withIndex { catalog, _, _ in try catalog.readOrigins(fact, workspace: database) }
    }

    public func saveOrigins(_ draft: MemoryOrigins) throws {
        try requireDesktop()
        let scan = try withIndex { store, _, scan in
            let current = try store.readOrigins(draft.fact, workspace: database)
            guard current.rowID == draft.rowID, current.revision == draft.revision, current.passages == draft.passages else { throw MemoryOrigins.changed }
            return scan
        }
        try database.transaction {
            try authorize(scan)
            guard draft.fact.active(at: Date()) else { throw MemoryOrigins.changed }
            try database.save(MemoryOriginReview(id: draft.rowID ?? UUID(), version: UUID(), factID: draft.fact.id, choices: draft.choices))
        }
        _ = try synchronize()
    }
}
