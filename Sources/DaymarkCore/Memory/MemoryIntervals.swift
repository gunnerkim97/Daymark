import Foundation

/// A comparison of effective dates in the *currently authorized* evidence.
/// This does not recreate an earlier workspace or an agent's earlier beliefs.
public struct MemoryIntervals: Sendable {
    public enum Coverage: String, Sendable {
        case gap, covered, overlap, conflict
    }
    public struct Span: Identifiable, Sendable, Equatable {
        public var id: Date { start }
        public let start: Date
        public let end: Date
        public var seconds: TimeInterval { end.timeIntervalSince(start) }
        public let coverage: Coverage
        /// Zero-based positions in the enclosing comparison's rows.
        public let members: [Int]
        public let disputed: Set<Int>
    }
    public struct Row: Identifiable, Sendable {
        public var id: String { fact.id }
        public let fact: MemoryFact
        public let begins: Date
        public var usesRecordDate: Bool { fact.validFrom == nil }
        public var ends: Date? { fact.validUntil }
    }

    public let fingerprint: String
    public let anchor: MemoryFact
    public let start: Date
    public let end: Date
    public let rows: [Row]
    public let spans: [Span]
    public let omittedUnreviewed: Int
    public let outsideRange: Int
    public let rejected: Int
    public let emptyRanges: Int
    public var gapSeconds: TimeInterval { duration(of: .gap) }
    public var conflictSeconds: TimeInterval { duration(of: .conflict) }
    public func duration(of coverage: Coverage) -> TimeInterval {
        spans.lazy.filter { $0.coverage == coverage }.reduce(0) { $0 + $1.seconds }
    }
    public func span(at instant: Date) -> Span? {
        spans.first { $0.start <= instant && instant < $0.end }
    }

    static let maximum = 256

    static func build(anchor: MemoryFact, facts: [MemoryFact], from: Date, until: Date,
                      includeSuggestions: Bool) throws -> Self {
        let start = MemoryKey.second(from), end = MemoryKey.second(until)
        guard start.timeIntervalSince1970.isFinite, end.timeIntervalSince1970.isFinite,
              start < end, end.timeIntervalSince(start).isFinite else {
            throw DaymarkError("Choose an end after the start. The comparison uses whole seconds.")
        }
        guard facts.count <= maximum else {
            throw DaymarkError("This subject has more than \(maximum) claims for this relationship. Use the timeline to check them individually.")
        }
        var rows = [Row]()
        var rejected = 0, omitted = 0, outside = 0, empty = 0
        for fact in facts {
            guard fact.project == anchor.project, fact.subject.id == anchor.subject.id,
                  fact.predicate == anchor.predicate else { throw MemoryRetry.changed }
            if fact.trust == .rejected { rejected += 1; continue }
            if !includeSuggestions && !fact.trust.established { omitted += 1; continue }
            // Do not extend an undated assertion into the indefinite past.
            // Use only dates in the current, bounded evidence preview.
            let lower = fact.validFrom ?? fact.evidence.map(\.recordedAt).min() ?? fact.updated
            if !fact.active(at: lower) { empty += 1; continue }
            if lower >= end || fact.validUntil.map({ $0 <= start }) == true {
                outside += 1
                continue
            }
            rows.append(Row(fact: fact, begins: lower))
        }
        rows.sort { $0.begins == $1.begins ? $0.id < $1.id : $0.begins < $1.begins }
        var additions = [Date: [Int]](), removals = [Date: [Int]]()
        for (i, row) in rows.enumerated() {
            additions[max(start, row.begins), default: []].append(i)
            removals[min(end, row.ends ?? end), default: []].append(i)
        }
        let boundaries = Set(additions.keys).union(removals.keys).union([start, end]).sorted()
        var active = Set<Int>(), spans = [Span]()
        // Remove endings before accepting starts. Every span is half open.
        for (lower, upper) in zip(boundaries, boundaries.dropFirst()) {
            if let ending = removals[lower] { active.subtract(ending) }
            if let starting = additions[lower] { active.formUnion(starting) }
            let indices = active.sorted()
            var affirmed = Set<String>(), denied = Set<String>(), disputed = Set<Int>()
            for i in indices {
                let fact = rows[i].fact
                if fact.negated { denied.insert(fact.object.id) } else { affirmed.insert(fact.object.id) }
            }
            let exclusive = anchor.predicate.unique && affirmed.count > 1
            for i in indices {
                let fact = rows[i].fact
                let incompatible = fact.negated ? affirmed.contains(fact.object.id)
                    : exclusive || denied.contains(fact.object.id)
                if incompatible { disputed.insert(i) }
            }
            let coverage: Coverage = !disputed.isEmpty ? .conflict : indices.isEmpty ? .gap
                : indices.count > 1 ? .overlap : .covered
            spans.append(.init(start: lower, end: upper, coverage: coverage,
                               members: indices, disputed: disputed))
        }
        let inputs = facts.map { fact in
            MemoryKey.make("d", fact.id, fact.revision, fact.trust.rawValue,
                           fact.validFrom?.ISO8601Format() ?? "", fact.validUntil?.ISO8601Format() ?? "",
                           fact.updated.ISO8601Format(), fact.supersededBy ?? "",
                           fact.evidence.map { $0.recordedAt.ISO8601Format() }.sorted().joined())
        }.sorted().joined()
        let version = MemoryKey.make("v", anchor.id, String(start.timeIntervalSince1970),
                                     String(end.timeIntervalSince1970), String(includeSuggestions), inputs)
        return Self(fingerprint: version, anchor: anchor, start: start, end: end, rows: rows, spans: spans,
                    omittedUnreviewed: omitted, outsideRange: outside, rejected: rejected, emptyRanges: empty)
    }
}

extension MemoryService {
    /// Restrict the comparison to one subject, predicate and exact project
    /// (including the unassigned scope) in a single authorized read.
    public func compareDates(fact id: String, project: UUID? = nil, from: Date, until: Date,
                             includeSuggestions: Bool = false) throws -> MemoryIntervals {
        try withIndex { store, scope, _ in
            guard let anchor = try store.fact(id, project: scope.selected(project)) else {
                throw DaymarkError("This claim is unavailable. Refresh Memory and check the selected project.")
            }
            // The endpoints index covers the complete key. Never return a
            // convincing timeline if we had to truncate its inputs.
            let facts = try store.read(MemoryFact.self,
                "SELECT body FROM facts WHERE subject=? AND project=? AND predicate=? LIMIT ?",
                [anchor.subject.id, anchor.projectCode, anchor.predicate.rawValue, String(MemoryIntervals.maximum + 1)])
            return try MemoryIntervals.build(anchor: anchor, facts: facts, from: from, until: until,
                                             includeSuggestions: includeSuggestions)
        }
    }
}
