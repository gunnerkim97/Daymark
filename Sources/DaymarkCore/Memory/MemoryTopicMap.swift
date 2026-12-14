import Foundation

struct RustMapField: Encodable, Sendable {
    let id: String
    let slot: Int
}

struct RustMapResult: Decodable, Sendable {
    let ids: [String]
    let cosines: [Double]
    let points: [[Double]]
    let retained: Double
}

public enum MemoryTopicField: String, CaseIterable, Sendable {
    case passage, statement

    public func excerpt(_ fact: MemoryFact) -> String? {
        switch self {
        case .passage: fact.evidence.first.map { MemoryFact.indexedExcerpt($0.quote) }
        case .statement: MemoryFact.indexedExcerpt(fact.statement)
        }
    }
}

/// A single, authorized window of current claims. Map coordinates approximate
/// the geometry. The ranking for a selected point always uses the original
/// cosines, including negative values and ties. Similarity adds no graph link.
public struct MemoryTopicMap: Sendable {
    public struct Point: Sendable, Identifiable {
        public let fact: MemoryFact
        public let x: Double
        public let y: Double
        public var id: String { fact.id }
    }

    public struct Neighbor: Identifiable, Sendable {
        public let point: Point
        public let cosine: Double
        public var id: String { point.id }
    }

    public let field: MemoryTopicField
    public let points: [Point]
    public let retained: Double
    public let model: String?
    public let candidates: Int
    private let cosines: [Double]
    private let indices: [String: Int]
    public var missing: Int { candidates - points.count }
    public func point(_ id: String?) -> Point? { id.flatMap { indices[$0] }.map { points[$0] } }

    public func cosine(_ a: String, _ b: String) -> Double? {
        guard let i = indices[a], let j = indices[b] else { return nil }
        if i == j { return 1 }
        let row = max(i, j)
        return cosines[row * (row - 1) / 2 + min(i, j)]
    }

    public func neighbors(of id: String, differentSources: Bool = false) -> [Neighbor] {
        guard let target = point(id) else { return [] }
        let keys = Set(target.fact.evidence.map(\.source))
        if differentSources && (keys.isEmpty || target.fact.evidence.count != target.fact.evidenceCount) { return [] }
        return points.compactMap { other -> Neighbor? in
            guard other.id != id, let value = cosine(id, other.id) else { return nil }
            if differentSources {
                let citations = other.fact.evidence
                guard !citations.isEmpty, citations.count == other.fact.evidenceCount,
                      citations.allSatisfy({ !keys.contains($0.source) }) else { return nil }
            }
            return Neighbor(point: other, cosine: value)
        }.sorted {
            $0.cosine == $1.cosine ? $0.id < $1.id : $0.cosine > $1.cosine
        }
    }

    init(_ result: RustMapResult, rows: [MemoryFact], field: MemoryTopicField, model: String?) throws {
        let count = result.ids.count
        guard count <= MemoryAtlasRequest.pageSize, count <= rows.count,
              count == result.points.count, count * (count - 1) / 2 == result.cosines.count,
              (0...1).contains(result.retained), Set(result.ids).count == count,
              result.cosines.allSatisfy({ (-1...1).contains($0) }) else { throw MemoryEngineFault.interrupted }
        let facts = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.field = field
        self.model = model
        candidates = rows.count
        retained = result.retained
        cosines = result.cosines
        indices = Dictionary(uniqueKeysWithValues: result.ids.enumerated().map { ($1, $0) })
        points = try result.ids.enumerated().map { index, id in
            let xy = result.points[index]
            guard let fact = facts[id], xy.count == 2, xy.allSatisfy({ $0.isFinite && abs($0) <= 2.001 }) else {
                throw MemoryEngineFault.interrupted
            }
            return Point(fact: fact, x: xy[0], y: xy[1])
        }
    }
}

extension MemoryService {
    func topicMap(_ rows: [MemoryFact], project: UUID?, field: MemoryTopicField) throws -> MemoryTopicMap {
        try requireDesktop()
        return try withIndex { catalog, scope, _ in
            let selected = try scope.selected(project)
            let settings = scope.policy.embedding
            let name = settings.provider == .off ? nil : settings.displayName
            let empty = RustMapResult(ids: [], cosines: [], points: [], retained: 0)
            let ids = rows.map(\.id)
            guard rows.count <= MemoryAtlasRequest.pageSize,
                  Set(ids).count == ids.count,
                  try catalog.facts(ids, project: selected) == rows,
                  rows.allSatisfy({ $0.active(at: Date()) }) else { throw MemoryRetry.changed }
            guard name != nil, !rows.isEmpty else {
                return try MemoryTopicMap(empty, rows: rows, field: field, model: name)
            }
            // Resolve the exact stored key. A provider can omit a Korean
            // statement, for example, making the first slot a different text.
            let namespace = settings.identity
            var fields = [RustMapField]()
            for fact in rows {
                try Task.checkCancellation()
                guard let excerpt = field.excerpt(fact), settings.accepts(excerpt) else { continue }
                let key = MemoryKey.make("v", namespace, excerpt)
                if let slot = try catalog.values("SELECT slot FROM representations WHERE fact=? AND key=?",
                                                 [fact.id, key]).first.flatMap(Int.init) {
                    fields.append(.init(id: fact.id, slot: slot))
                }
            }
            let projection = fields.isEmpty ? empty : try catalog.index.project(fields, project: selected?.uuidString)
            try Task.checkCancellation()
            guard Set(projection.ids) == Set(fields.map(\.id)), rows.allSatisfy({ $0.active(at: Date()) }) else {
                throw MemoryRetry.changed
            }
            return try MemoryTopicMap(projection, rows: rows, field: field, model: name)
        }
    }
}
