import Foundation

/// The maps and the keyboard lists consume the same authorized window. A
/// window is a bounded view of the ledger, never a second source of truth.
public struct MemoryAtlasRequest: Equatable, Sendable {
    public enum Lens: String, CaseIterable, Sendable { case links, similarity, history, topics }
    public enum Review: String, CaseIterable, Sendable {
        case all, confirmed, statements, unverified
        func accepts(_ value: MemoryTrust) -> Bool {
            switch self {
            case .all: true
            case .confirmed: value == .confirmed
            case .statements: value == .statement
            case .unverified: !value.established && value != .rejected
            }
        }
    }
    public var lens: Lens = .links
    public var mapField: MemoryTopicField = .passage
    public var review: Review = .all
    public var category: MemoryClass?
    public var search = ""
    public var origin: String?
    public var isolate: String?
    public var depth = 1
    public var offset = 0
    public var otherSources = false
    public var otherEntities = false

    public static let pageSize = 160
    public init() {}

    public var filtered: Bool {
        review != .all || category != nil || !search.isEmpty || (lens == .similarity && (otherSources || otherEntities))
    }

    public func clearingFilters() -> Self {
        var next = self
        next.review = .all
        next.category = nil
        next.search = ""
        next.otherSources = false
        next.otherEntities = false
        next.offset = 0
        return next
    }

    private func accepts(_ fact: MemoryFact, term: String) -> Bool {
        guard review.accepts(fact.trust), category == nil || category == fact.category else { return false }
        guard !term.isEmpty else { return true }
        let fields = [fact.subject.name, fact.predicate.label, fact.object.name, fact.statement] +
            fact.subject.aliases + fact.object.aliases + fact.evidence.map(\.title)
        return fields.contains { $0.localizedStandardContains(term) }
    }

    /// No query embedding or model call. Use only existing authorized vectors.
    /// Recheck the origin after a multi-read so an edited citation is never
    /// combined with an earlier version of the starting point.
    public func read(from service: MemoryService, project: UUID? = nil) throws -> MemoryAtlasSnapshot {
        try Task.checkCancellation()
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = Self.pageSize
        var center: MemoryFact?
        var matches = [MemoryNeighbor]()
        var count = 0
        var more = false
        var rows = [MemoryFact]()
        switch lens {
        case .similarity:
            let options: [MemoryFact]
            if let origin {
                let selected = try service.fact(origin, project: project)
                options = selected.active(at: Date()) ? [selected] : []
            } else {
                options = try service.timeline(project: project, filter: .current, limit: 6)
            }
            for candidate in options {
                try Task.checkCancellation()
                let nearby = try service.similar(to: candidate.id, project: project, limit: 60)
                center = candidate
                count = nearby.count
                let sources = Set(candidate.evidence.map(\.source))
                matches = nearby.filter { neighbor in
                    guard neighbor.id != candidate.id, neighbor.match.semantic.isFinite, neighbor.match.semantic > 0,
                          accepts(neighbor.fact, term: term) else { return false }
                    if otherEntities {
                        let endpoints = [candidate.subject.id, candidate.object.id]
                        if endpoints.contains(neighbor.fact.subject.id) || endpoints.contains(neighbor.fact.object.id) { return false }
                    }
                    if otherSources {
                        // Only complete previews establish disjoint source lists.
                        guard !sources.isEmpty, candidate.evidenceCount == candidate.evidence.count,
                              neighbor.fact.evidenceCount == neighbor.fact.evidence.count,
                              !neighbor.fact.evidence.isEmpty else { return false }
                        return neighbor.fact.evidence.allSatisfy { !sources.contains($0.source) }
                    }
                    return true
                }
                if !nearby.isEmpty { break }
            }
            if let selected = center {
                guard try service.fact(selected.id, project: project) == selected, selected.active(at: Date()) else {
                    throw DaymarkError("This starting point changed. Reopen it to see the latest comparisons.")
                }
            }
            rows = matches.map(\.fact)
        case .links, .history, .topics:
            let window: [MemoryFact]
            if let isolate, lens == .links {
                let neighbors = try service.expand(isolate, project: project, hops: min(2, max(1, depth)), limit: limit + 1)
                window = neighbors.map(\.fact)
            } else {
                window = try service.timeline(project: project, entity: isolate, category: category,
                                              filter: lens == .history ? .all : .current, limit: limit + 1, offset: max(0, offset))
            }
            more = window.count > limit
            count = min(limit, window.count)
            rows = window.prefix(limit).filter { accepts($0, term: term) }
        }
        try Task.checkCancellation()
        let map = lens == .topics ? try service.topicMap(rows, project: project, field: mapField) : nil
        return MemoryAtlasSnapshot(request: self, facts: rows, center: center, matches: matches,
                                   inspected: count, more: more, map: map)
    }
}

public struct MemoryAtlasSnapshot: Identifiable, Sendable {
    public let id = UUID()
    public let request: MemoryAtlasRequest
    public let facts: [MemoryFact]
    public let center: MemoryFact?
    public let matches: [MemoryNeighbor]
    public let inspected: Int
    public let more: Bool
    public let map: MemoryTopicMap?
    public let groups: [MemoryAtlasGroup]
    public let days: [MemoryAtlasDay]
    public let nextChange: Date?

    init(request: MemoryAtlasRequest, facts: [MemoryFact], center: MemoryFact?, matches: [MemoryNeighbor],
         inspected: Int, more: Bool, map: MemoryTopicMap? = nil) {
        self.map = map
        self.request = request
        self.facts = facts
        self.center = center
        self.matches = matches
        self.inspected = inspected
        self.more = more
        groups = request.lens == .links ? MemoryAtlasGroup.partition(facts, isolate: request.isolate) : []
        days = request.lens == .history ? MemoryAtlasDay.ledger(facts) : []
        let now = Date()
        nextChange = (facts + [center].compactMap { $0 }).flatMap { [$0.validFrom, $0.validUntil] }
            .compactMap { $0 }.filter { $0 > now }.min()
    }
}

/// Dates here describe evidence or explicit validity. A later edit cannot
/// recover deleted prose or establish an event time that was never recorded.
public struct MemoryAtlasDay: Identifiable, Sendable, Equatable {
    public struct Event: Identifiable, Sendable, Equatable {
        public enum Kind: String, Sendable { case recorded, began, ended, replaced, undated }
        public let fact: MemoryFact
        public let kind: Kind
        public let date: Date?
        public var id: String { fact.id + "/" + kind.rawValue }
    }
    public let date: Date?
    public let events: [Event]
    public var id: Date? { date }

    public static func ledger(_ facts: [MemoryFact], calendar: Calendar = .current) -> [Self] {
        var records = [Event]()
        for fact in facts {
            if fact.updated > .distantPast, fact.updated != fact.validFrom && fact.updated != fact.validUntil {
                records.append(Event(fact: fact, kind: .recorded, date: fact.updated))
            }
            if let first = fact.validFrom { records.append(Event(fact: fact, kind: .began, date: first)) }
            if let last = fact.validUntil {
                records.append(Event(fact: fact, kind: fact.supersededBy == nil ? .ended : .replaced, date: last))
            }
            if fact.updated <= .distantPast, fact.validFrom == nil, fact.validUntil == nil {
                records.append(Event(fact: fact, kind: .undated, date: nil))
            }
        }
        let grouped = Dictionary(grouping: records) { item in item.date.map(calendar.startOfDay(for:)) }
        return grouped.map { key, values in
            Self(date: key, events: values.sorted {
                if $0.date != $1.date { return ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                return $0.id < $1.id
            })
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }
}
