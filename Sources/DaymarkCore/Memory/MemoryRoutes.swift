import Foundation

/// Route guards constrain each relationship. A chain never implies a new
/// assertion between the chosen endpoints.
public enum MemoryRouteTrust: String, Sendable, CaseIterable {
    case any, sourced, confirmed

    func allows(_ step: MemoryPathStep) -> Bool {
        if self == .any { return true }
        guard !step.contested, !step.fact.negated, step.fact.evidenceCount > 0,
              step.fact.trust.established else { return false }
        return self != .confirmed || step.fact.trust == .confirmed
    }
}

public struct MemoryRoute: Equatable, Sendable {
    public enum State: String, Sendable { case found, noMatch, limited }
    public let state: State
    public let steps: [MemoryPathStep]
    public let skipped: Int

    fileprivate init(_ state: State, _ steps: [MemoryPathStep] = [], skipped: Int = 0) {
        self.state = state
        self.steps = steps
        self.skipped = skipped
    }
}

public struct MemoryRoutes: Sendable {
    public let primary: MemoryRoute
    /// Nil when the caller requested one path or the primary search did not
    /// return a path. With two paths, the sets of underlying records and
    /// relationship IDs are disjoint. They can still share intermediate names.
    public let alternate: MemoryRoute?
    public let nextTransition: Date?
}

extension MemoryService {
    public func routes(from start: String, to end: String, project: UUID? = nil, hops: Int = 8,
                       trust: MemoryRouteTrust = .any, forward: Bool = false,
                       alternate: Bool = false) throws -> MemoryRoutes {
        guard start != end else { throw DaymarkError("Choose two different names.") }
        guard (1...16).contains(hops) else { throw DaymarkError("Choose between 1 and 16 steps.") }
        return try withIndex { store, scope, _ in
            let selected = try scope.selected(project)
            let deadline = try store.state()?.nextChange
            var search = RouteSearch(store: store, start: start, end: end, project: selected,
                                     hops: hops, trust: trust, forward: forward)
            let primary = try search.run()
            var second: MemoryRoute?
            if alternate && primary.state == .found {
                second = try search.beside(primary)
            }
            try Task.checkCancellation()
            // The index may have crossed a validity boundary during a longer
            // search. Reread it even if the result happened to be empty.
            guard deadline.map({ $0 > Date() }) ?? true else { throw MemoryRetry.changed }
            return MemoryRoutes(primary: primary, alternate: second, nextTransition: deadline)
        }
    }
}

/// Rust traverses only the requested project. Verify its shortest route under
/// the same read transaction, remove every ineligible edge and search again.
/// Removing rejected edges cannot eliminate an eligible route. Filtering a
/// single returned path without rerunning BFS would miss longer valid routes.
private struct RouteSearch {
    let store: MemoryCatalog
    let start: String
    let end: String
    let project: UUID?
    let hops: Int
    let trust: MemoryRouteTrust
    let forward: Bool
    var excluded = Set<String>()
    var records = [String: Set<String>]()
    var remaining = 16_384

    mutating func beside(_ first: MemoryRoute) throws -> MemoryRoute {
        var prior = Set<String>()
        for step in first.steps {
            guard let ids = try supportingRecords(step.id) else { return MemoryRoute(.limited) }
            prior.formUnion(ids)
            excluded.insert(step.id)
        }
        return try run(avoiding: prior)
    }

    /// Look through every observation. Two different extraction entries can
    /// refer to one note. A fact's inline previews can also omit later quotes.
    /// Limit actual observations read, including duplicates. Never accept
    /// overlap on the basis of a partial set.
    mutating func supportingRecords(_ id: String) throws -> Set<String>? {
        if let found = records[id] { return found }
        let query = """
            SELECT origin,json_extract(body,'$.evidence.source.kind'),
                   json_extract(body,'$.evidence.source.id')
            FROM observations WHERE fact=? LIMIT ?
            """
        var result = Set<String>()
        var count = 0
        try store.db.memoryQuery(query, [id, String(remaining + 1)]) { row in
            count += 1
            let origin = memoryText(row)
            let kind = memoryText(row, 1)
            guard !origin.isEmpty, !kind.isEmpty, let uuid = UUID(uuidString: memoryText(row, 2)) else {
                throw MemoryRetry.changed
            }
            result.insert(origin)
            result.insert(MemorySourceKey(kind: kind, id: uuid).key)
        }
        guard count > 0 else { throw MemoryRetry.changed }
        guard count <= remaining else { return nil }
        remaining -= count
        records[id] = result
        return result
    }

    mutating func run(avoiding prior: Set<String> = []) throws -> MemoryRoute {
        let initial = excluded.count
        // At 16 hops, two 24-pass searches plus the first path still fit
        // comfortably under the engine's 1,024-edge exclusion cap.
        for _ in 0..<24 {
            try Task.checkCancellation()
            let ids = try store.index.path(start, end, project: project?.uuidString, hops: hops,
                                           forward: forward, excluding: excluded)
            if ids.isEmpty { return MemoryRoute(.noMatch, skipped: excluded.count - initial) }
            let facts = try store.facts(ids, project: project)
            guard facts.count == ids.count, facts.count <= hops else { throw MemoryRetry.changed }
            var steps = [MemoryPathStep]()
            var cursor = start
            var rejects = Set<String>()
            let now = Date()
            for fact in facts {
                guard !excluded.contains(fact.id), fact.active(at: now),
                      cursor == fact.subject.id || cursor == fact.object.id else { throw MemoryRetry.changed }
                let step = MemoryPathStep(fact: fact, reversed: cursor != fact.subject.id,
                                          contested: try store.conflicts(fact))
                guard !forward || !step.reversed else { throw MemoryRetry.changed }
                cursor = step.to.id
                steps.append(step)
                if !trust.allows(step) {
                    rejects.insert(fact.id)
                } else if !prior.isEmpty {
                    guard let sources = try supportingRecords(fact.id) else {
                        return MemoryRoute(.limited, skipped: excluded.count - initial)
                    }
                    if !sources.isDisjoint(with: prior) { rejects.insert(fact.id) }
                }
            }
            guard cursor == end else { throw MemoryRetry.changed }
            if rejects.isEmpty { return MemoryRoute(.found, steps, skipped: excluded.count - initial) }
            excluded.formUnion(rejects)
        }
        return MemoryRoute(.limited, skipped: excluded.count - initial)
    }
}
