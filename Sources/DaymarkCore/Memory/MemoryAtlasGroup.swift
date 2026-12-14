import Foundation

/// A group owns each assertion once, on its subject side. A link out of the
/// group keeps its real destination so it can be followed across the boundary.
public struct MemoryAtlasGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let root: MemoryEntity
    public let facts: [MemoryFact]
    public let entityCount: Int
    private let strength: [String: Int]

    private init(_ facts: [MemoryFact], preferred: String? = nil) {
        var scores = [String: Int]()
        var entities = [String: MemoryEntity]()
        var outgoing = [String: Int]()
        for item in facts {
            outgoing[item.subject.id, default: 0] += 1
            for endpoint in [item.subject, item.object] {
                entities[endpoint.id] = endpoint
                scores[endpoint.id, default: 0] += item.atlasWeight
            }
        }
        let center = preferred.flatMap { entities[$0] } ?? entities.values.sorted { a, b in
            if (a.kind == .value) != (b.kind == .value) { return b.kind == .value }
            if scores[a.id] != scores[b.id] { return (scores[a.id] ?? 0) > (scores[b.id] ?? 0) }
            if outgoing[a.id] != outgoing[b.id] { return outgoing[a.id, default: 0] > outgoing[b.id, default: 0] }
            return a.id < b.id
        }[0]
        self.facts = facts.sorted { a, b in
            if a.hasEndpoint(center.id) != b.hasEndpoint(center.id) { return a.hasEndpoint(center.id) }
            if a.atlasWeight != b.atlasWeight { return a.atlasWeight > b.atlasWeight }
            if a.updated != b.updated { return a.updated > b.updated }
            return a.id < b.id
        }
        strength = scores
        root = center
        id = facts.map(\.id).min()!
        entityCount = entities.count
    }

    /// Weighted local modularity moving, followed by an explicit connectivity
    /// pass. Shared values such as "Open" cannot merge unrelated projects.
    /// Only one level of the hierarchy is optimized in this bounded window.
    public static func partition(_ input: [MemoryFact], isolate: String? = nil) -> [Self] {
        guard !input.isEmpty else { return [] }
        let facts = input.sorted { $0.id < $1.id }
        if let isolate { return [Self(facts, preferred: isolate)] }

        var weights = [String: [String: Int]]()
        var names = Set<String>()
        for fact in facts {
            let a = fact.subject.id, b = fact.object.id
            names.insert(a)
            guard fact.object.kind != .value, fact.subject.kind != .value, a != b else { continue }
            names.insert(b)
            weights[a, default: [:]][b, default: 0] += fact.atlasWeight
            weights[b, default: [:]][a, default: 0] += fact.atlasWeight
        }
        let degree = weights.mapValues { $0.values.reduce(0, +) }
        let sum = degree.values.reduce(0, +)
        let order = names.sorted { a, b in
            let lhs = degree[a, default: 0], rhs = degree[b, default: 0]
            return lhs != rhs ? lhs > rhs : a < b
        }
        var label = Dictionary(uniqueKeysWithValues: order.map { ($0, $0) })
        var volume = degree
        for _ in 0..<12 {
            var changed = false
            for vertex in order {
                guard let incident = weights[vertex], let current = label[vertex], let d = degree[vertex] else { continue }
                volume[current, default: 0] -= d
                var byLabel = [String: Int]()
                for (adjacent, amount) in incident {
                    if let member = label[adjacent] { byLabel[member, default: 0] += amount }
                }
                // Keep integer arithmetic and a stable tie break. Never move
                // for equal gain. Sorting IDs removes dictionary order effects.
                func gain(_ key: String) -> Int {
                    byLabel[key, default: 0] * sum - d * volume[key, default: 0]
                }
                var best = current
                for key in byLabel.keys.sorted() where gain(key) > gain(best) { best = key }
                volume[best, default: 0] += d
                if best != current { label[vertex] = best; changed = true }
            }
            if !changed { break }
        }

        var component = [String: String]()
        for start in order where component[start] == nil {
            var stack = [start]
            component[start] = start
            while let vertex = stack.popLast() {
                for (next, _) in weights[vertex] ?? [:] where component[next] == nil && label[vertex] == label[next] {
                    component[next] = start
                    stack.append(next)
                }
            }
        }
        let assigned = Dictionary(grouping: facts) { component[$0.subject.id] ?? $0.subject.id }
        return assigned.values.map { Self($0) }.sorted { a, b in
            if a.entityCount != b.entityCount { return a.entityCount > b.entityCount }
            if a.facts.count != b.facts.count { return a.facts.count > b.facts.count }
            let first = a.facts[0].updated, second = b.facts[0].updated
            return first != second ? first > second : a.id < b.id
        }
    }

    /// Every displayed node is reached through a real claim. Starting from a
    /// row outside the viewport moves to its endpoint. A filter may have
    /// removed every bridge between two parts of a two-step neighborhood.
    public func scene(anchor: String? = nil, capacity: Int = 7) -> MemoryAtlasScene {
        let pinned = facts.first { $0.id == anchor } ?? facts[0]
        let center = pinned.hasEndpoint(root.id) ? root : pinned.subject
        var nodes = [center]
        var seen = Set([center.id])
        var tree = [pinned]
        for endpoint in [pinned.subject, pinned.object] where seen.insert(endpoint.id).inserted { nodes.append(endpoint) }
        let maxNodes = max(2, min(9, capacity))
        var distances = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.id == center.id ? 0 : 1) })
        while nodes.count < maxNodes {
            var next: (fact: MemoryFact, entity: MemoryEntity, depth: Int, priority: Int)?
            for fact in facts {
                let a = fact.subject, b = fact.object
                guard seen.contains(a.id) != seen.contains(b.id) else { continue }
                let (from, to) = seen.contains(a.id) ? (a, b) : (b, a)
                let depth = (distances[from.id] ?? 0) + 1
                let priority = fact.atlasWeight * 10 + min(25, strength[to.id] ?? 0)
                if let winner = next, depth > winner.depth || (depth == winner.depth && priority <= winner.priority) { continue }
                next = (fact, to, depth, priority)
            }
            guard let next else { break }
            seen.insert(next.entity.id)
            distances[next.entity.id] = next.depth
            nodes.append(next.entity)
            tree.append(next.fact)
        }
        let visible = facts.filter { seen.contains($0.subject.id) && seen.contains($0.object.id) }
        return MemoryAtlasScene(entities: nodes, facts: visible, tree: tree)
    }
}

public struct MemoryAtlasScene: Equatable, Sendable {
    public let entities: [MemoryEntity]
    public let facts: [MemoryFact]
    public let tree: [MemoryFact]
    public var root: MemoryEntity { entities[0] }

    /// The highlighted assertion wins when several claims share endpoints.
    /// Parallel assertions remain individually selectable in the list.
    public func strokes(highlighting selected: String) -> [MemoryFact] {
        let selectedFact = facts.first { $0.id == selected }
        var unique = Set<Set<String>>()
        var visible = [MemoryFact]()
        for item in [selectedFact].compactMap({ $0 }) + tree + facts {
            let key = Set([item.subject.id, item.object.id])
            if unique.insert(key).inserted { visible.append(item) }
            if visible.count >= entities.count + 1 { break }
        }
        return visible
    }

    public func next(at entity: String, after id: String?) -> MemoryFact? {
        let related = facts.filter { $0.hasEndpoint(entity) }
        if let index = related.firstIndex(where: { $0.id == id }) { return related[(index + 1) % related.count] }
        return related.first
    }
}

private extension MemoryFact {
    var atlasWeight: Int {
        let trustWeight: Int
        switch trust {
        case .confirmed: trustWeight = 8
        case .statement: trustWeight = 6
        case .inference: trustWeight = 4
        case .proposal: trustWeight = 3
        case .speculative: trustWeight = 2
        case .rejected: trustWeight = 1
        }
        return max(1, trustWeight + min(3, evidenceCount) - (object.kind == .value ? 4 : 0))
    }
    func hasEndpoint(_ key: String) -> Bool { subject.id == key || object.id == key }
}
