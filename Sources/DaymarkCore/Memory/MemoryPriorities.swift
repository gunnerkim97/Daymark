import Foundation

/// A personal ordering choice has no effect on source eligibility, trust,
/// conflicts, citation text, ordinary retrieval or the size of a briefing.
public enum MemoryPriority: String, Codable, Sendable, CaseIterable {
    case prefer, normal, less

    static func canRank(_ fact: MemoryFact, disputed: Bool) -> Bool {
        fact.project != nil && fact.trust.established && fact.evidenceCount > 0 && !fact.negated && !disputed
    }
}

struct MemoryRankingSnapshot: Sendable {
    let briefing: MemoryBriefing
    let candidates: [MemoryCandidate]
    let scan: MemoryScan
    let priorities: MemoryPriorities?
    let generation: UInt64?
    let transition: Date?
}

/// One bounded row per project. Never learn from clicks, repetition, model
/// responses or the presence of an item in a receipt.
struct MemoryPriorities: Record {
    static let kind = "memoryPriorities"
    static let limit = 64
    let id: UUID
    let version: UUID
    let scope: String
    let choices: [String: Mark]

    struct Mark: Codable, Equatable, Sendable {
        let priority: MemoryPriority
        let digest: String

        init(_ priority: MemoryPriority, _ fact: MemoryFact) throws {
            self.priority = priority
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            digest = MemoryKey.digest(try encoder.encode(fact))
        }

        func matches(_ fact: MemoryFact) throws -> Bool {
            try self == Mark(priority, fact)
        }
    }

    func adjust(_ candidates: [MemoryCandidate], project: UUID?, scope current: String) throws -> [MemoryCandidate] {
        guard id == project, scope == current, choices.count <= Self.limit else { return candidates }
        return try candidates.map { item in
            guard let mark = choices[item.fact.id], item.fact.project == project, try mark.matches(item.fact) else { return item }
            return item.adjusting(mark.priority)
        }
    }
}

public struct MemoryPriorityTrial: Sendable, Identifiable {
    public struct Row: Identifiable, Sendable {
        public let fact: MemoryFact
        public let conflict: Bool
        public let eligible: Bool
        public let candidate: Bool
        public let previous: MemoryPriority
        public var id: String { fact.id }
    }

    public let id = UUID()
    public let project: UUID
    public let title: String
    public let query: String
    public let budget: MemoryBudget
    public let model: String?
    public let fallback: String?
    public let receiptPositions: [String: Int]
    public let rows: [Row]
    public let standard: [MemorySelection]
    public let standardTokens: Int
    public let standardContext: String
    public let nextTransition: Date?
    public let stale: Int
    public private(set) var proposed: [MemorySelection]
    public private(set) var proposedContext: String
    public private(set) var proposedTokens: Int
    public private(set) var choices: [String: MemoryPriority]
    public private(set) var discardStale = false
    public var modified: Bool { discardStale || choices != initial }
    public var changed: Int {
        Set(choices.keys).union(initial.keys).filter { choices[$0] != initial[$0] }.count
    }
    public var moved: Int {
        let before = standard.map(\.id), after = proposed.map(\.id)
        return Set(before).union(after).filter { before.firstIndex(of: $0) != after.firstIndex(of: $0) }.count
    }

    fileprivate let generation: UInt64
    fileprivate let scan: MemoryScan
    fileprivate let saved: MemoryPriorities?
    private let candidates: [MemoryCandidate]
    private let initial: [String: MemoryPriority]
    private let limit: Int

    fileprivate init(snapshot: MemoryRankingSnapshot, project: UUID, title: String, request: MemoryRequest,
                     current: [MemoryFact], blocked: Set<String>, generation: UInt64,
                     previous: [MemoryReceiptCheck.Item]) throws {
        self.project = project
        self.title = title
        query = request.query
        budget = request.budget
        model = snapshot.briefing.receipt.model
        fallback = snapshot.briefing.receipt.fallback
        limit = request.limit
        self.generation = generation
        scan = snapshot.scan
        saved = snapshot.priorities
        nextTransition = snapshot.transition
        candidates = snapshot.candidates
        let plain = try MemoryContext.assemble(snapshot.candidates, limit: request.limit, budget: request.budget.rawValue)
        standard = plain.selections
        standardTokens = plain.tokens
        standardContext = plain.context
        proposed = snapshot.briefing.receipt.selections
        proposedContext = snapshot.briefing.context
        proposedTokens = snapshot.briefing.receipt.estimatedTokens

        var valid = [String: MemoryPriority]()
        if let profile = snapshot.priorities, profile.id == project, profile.scope == snapshot.scan.scope {
            for fact in current {
                guard let mark = profile.choices[fact.id], fact.project == project,
                      fact.active(at: Date()), MemoryPriority.canRank(fact, disputed: blocked.contains(fact.id)),
                      try mark.matches(fact) else { continue }
                valid[fact.id] = mark.priority
            }
        }
        initial = valid
        choices = valid
        stale = (snapshot.priorities?.choices.count ?? 0) - valid.count

        // Keep menu targets stable as positions move. Include saved choices
        // that missed this shortlist without inserting them into the ranking.
        var positions = [String: Int]()
        var history = [MemoryFact]()
        for item in previous where item.status == .current {
            guard let fact = item.fact, fact.project == project else { continue }
            positions[fact.id] = item.id
            history.append(fact)
        }
        receiptPositions = positions
        var list = [Row]()
        var seen = Set<String>()
        let matches = Dictionary(snapshot.candidates.map { ($0.fact.id, $0) }, uniquingKeysWith: { first, _ in first })
        var combined = history
        combined.append(contentsOf: plain.facts)
        combined.append(contentsOf: snapshot.briefing.facts)
        combined.append(contentsOf: current)
        combined.append(contentsOf: snapshot.candidates.map(\.fact))
        for fact in combined {
            guard seen.insert(fact.id).inserted else { continue }
            let match = matches[fact.id]
            guard fact.project == project, match != nil || valid[fact.id] != nil || positions[fact.id] != nil else { continue }
            let conflict = match?.conflicting ?? blocked.contains(fact.id)
            list.append(Row(fact: fact, conflict: conflict, eligible: MemoryPriority.canRank(fact, disputed: conflict),
                            candidate: match != nil, previous: valid[fact.id] ?? .normal))
        }
        rows = list
    }

    public mutating func set(_ priority: MemoryPriority, for id: String) throws {
        guard rows.contains(where: { $0.id == id && $0.eligible }) else {
            throw DaymarkError("Choose a current, undisputed source statement or confirmed claim.")
        }
        var next = choices
        next[id] = priority == .normal ? nil : priority
        guard next.count <= MemoryPriorities.limit else {
            throw DaymarkError("A project can have 64 choices. Reset one before adding another.")
        }
        try apply(next)
    }

    public mutating func reset() throws {
        try apply(initial)
        discardStale = false
    }

    public mutating func clear() throws {
        try apply([:])
        discardStale = stale > 0
    }

    private mutating func apply(_ values: [String: MemoryPriority]) throws {
        let ordered = candidates.map { $0.adjusting(values[$0.fact.id] ?? .normal) }
        let result = try MemoryContext.assemble(ordered, limit: limit, budget: budget.rawValue)
        choices = values
        proposed = result.selections
        proposedTokens = result.tokens
        proposedContext = result.context
    }
}

extension MemoryService {
    public func tryPriorities(project: UUID, query: String = "", budget: MemoryBudget = .normal,
                              receipt: UUID? = nil) async throws -> MemoryPriorityTrial {
        try requireDesktop()
        var request = MemoryRequest(MemoryKey.clean(query), project: project, budget: budget, session: true)
        request.allowLocalServer = false
        request.recordReceipt = false
        let snapshot = try await rankMemory(request, boundTo: nil, approveServerQuery: false, expectedPolicy: nil)
        try Task.checkCancellation()
        return try withIndex { store, scope, scan in
            let key = MemorySourceKey(kind: Project.kind, id: project)
            guard scope.providers.contains(.projects), !scope.policy.exclusions.contains(key),
                  let name = try store.values("SELECT title FROM catalog WHERE origin=? AND occurrences>0", [key.key]).first,
                  !name.isEmpty else {
                throw DaymarkError("Choose an indexed project in Memory before editing its briefing priorities.")
            }
            guard snapshot.scan == scan, let generation = snapshot.generation,
                  generation == (try store.state()?.generation) else { throw MemoryRetry.changed }
            var current = [MemoryFact]()
            var blocked = Set<String>()
            if let saved = snapshot.priorities, saved.id == project, saved.scope == scan.scope {
                guard saved.choices.count <= MemoryPriorities.limit else { throw MemoryRetry.changed }
                current = try store.facts(saved.choices.keys.sorted(), project: project)
                for fact in current where try store.conflicts(fact) { blocked.insert(fact.id) }
            }
            var previous = [MemoryReceiptCheck.Item]()
            if let receipt {
                let result = try store.inspectReceipt(receipt, project: project, scope: scope, budget: budget)
                previous = result.items
                for item in previous where item.conflicting {
                    if let fact = item.fact { blocked.insert(fact.id) }
                }
            }
            guard snapshot.transition.map({ $0 > Date() }) ?? true else { throw MemoryRetry.changed }
            return try MemoryPriorityTrial(snapshot: snapshot, project: project, title: name, request: request,
                                           current: current, blocked: blocked, generation: generation, previous: previous)
        }
    }

    public func savePriorities(_ trial: MemoryPriorityTrial) throws {
        try requireDesktop()
        guard trial.modified, trial.choices.count <= MemoryPriorities.limit else {
            throw DaymarkError("Change a priority before saving.")
        }
        var marks = [String: MemoryPriorities.Mark]()
        for row in trial.rows {
            guard let priority = trial.choices[row.id] else { continue }
            guard row.eligible, row.fact.project == trial.project, row.fact.active(at: Date()) else { throw MemoryRetry.changed }
            marks[row.id] = try .init(priority, row.fact)
        }
        guard marks.count == trial.choices.count else { throw MemoryRetry.changed }
        // Keep the order used by synchronize. The workspace write updates
        // MemoryScan.rules, so the next access performs a metadata refresh.
        let store = try MemoryCatalog(database)
        try store.db.transaction {
            try database.transaction {
                try authorize(trial.scan)
                let state = try store.state()
                guard state?.tagScreen == MemoryCatalog.tagScreenVersion,
                      state?.generation == trial.generation, state?.scan == trial.scan,
                      trial.nextTransition.map({ $0 > Date() }) ?? true,
                      try database.get(MemoryPriorities.self, id: trial.project) == trial.saved else {
                    throw MemoryRetry.changed
                }
                try Task.checkCancellation()
                if marks.isEmpty {
                    try database.delete(MemoryPriorities.self, id: trial.project)
                } else {
                    let value = MemoryPriorities(id: trial.project, version: UUID(), scope: trial.scan.scope, choices: marks)
                    try database.save(value)
                }
            }
        }
    }
}
