import Foundation

/// Compare just the ranked positions of one previous briefing. Neither the
/// original query nor an old copy of an evidence passage is needed.
public struct MemoryReceiptCheck: Sendable, Equatable {
    public enum Status: String, Sendable {
        case current, revised, newConflict, clearedConflict, replaced, unavailable
    }

    public struct Item: Sendable, Identifiable, Equatable {
        /// One-based position in the original context, including omitted rows.
        public let id: Int
        public let status: Status
        public let fact: MemoryFact?
        public let conflicting: Bool
    }

    /// Only claims that can still be rendered exactly as they were.
    public let remaining: MemoryBriefing
    public let items: [Item]
    /// Current evidence for changed claims. Never contains withdrawn quotes.
    public let context: String
    public let budget: MemoryBudget
    public let included: Set<String>
    public let omitted: Int
    public var estimatedTokens: Int { MemoryContext.estimate(context.utf8.count) }
    public var unchanged: Int { remaining.facts.count }
    public var unavailable: Int { items.filter { $0.status == .unavailable }.count }
    public var updated: Int { items.count - unchanged - unavailable }

    fileprivate init(remaining: MemoryBriefing, items: [Item], budget: MemoryBudget) throws {
        self.remaining = remaining
        self.items = items
        self.budget = budget
        var text = ""
        var included = Set<String>()
        // When several historical positions lead to one current claim, send
        // one line at most. A still-valid line can already be reused.
        var seen = Set(remaining.facts.map(\.id))
        var omitted = 0
        for item in items {
            guard let fact = item.fact, seen.insert(fact.id).inserted else { continue }
            let prefix = text.isEmpty ? MemoryContext.preamble : text
            for cap in [420, 180, 64, 0] {
                let line = try MemoryContext.line(fact, excerptLimit: cap, conflicting: item.conflicting)
                guard MemoryContext.estimate(prefix.utf8.count + 1 + line.utf8.count) <= budget.rawValue else { continue }
                text = prefix + "\n" + line
                included.insert(fact.id)
                break
            }
            if !included.contains(fact.id) { omitted += 1 }
        }
        self.context = text
        self.included = included
        self.omitted = omitted
    }
}

private extension MemoryCatalog {
    func currentClaim(_ initial: MemoryFact, at now: Date) throws -> MemoryFact? {
        // An unscoped receipt may span projects. Each chain must remain in
        // its own project even if that project is nil (unfiled).
        var fact = initial
        var visited: Set<String> = [initial.id]
        while !fact.active(at: now) {
            guard visited.count <= 8, let next = fact.supersededBy, visited.insert(next).inserted,
                  let replacement = try self.fact(next, project: initial.project),
                  replacement.project == initial.project else { return nil }
            fact = replacement
        }
        // Review only permits a trusted target. A later change in the
        // target's evidence can remove that trust without breaking its ID.
        guard visited.count == 1 || fact.trust.established else { return nil }
        return fact
    }
}

extension MemoryService {
    /// Check the original ordering under a single, freshly authorized read.
    /// This does not run a new query, call a model or record another receipt.
    public func checkReceipt(_ id: UUID, project: UUID? = nil,
                             budget: MemoryBudget = .compact) throws -> MemoryReceiptCheck {
        try withIndex { store, scope, _ in
            try store.inspectReceipt(id, project: project, scope: scope, budget: budget)
        }
    }
}

extension MemoryCatalog {
    func inspectReceipt(_ id: UUID, project: UUID?, scope: MemoryScope, budget: MemoryBudget) throws -> MemoryReceiptCheck {
        let project = try scope.selected(project)
        guard let receipt = try self.read(MemoryReceipt.self, "SELECT body FROM receipts WHERE id=?", [id.uuidString]).first,
              receipt.id == id, project == nil || receipt.project == project,
              receipt.selections.count <= 60 else { throw DaymarkError("This receipt is unavailable.") }
        let now = Date()
        var items = [MemoryReceiptCheck.Item]()
        var facts = [MemoryFact]()
        var lines = [String]()
        for (offset, choice) in receipt.selections.enumerated() {
            let position = offset + 1
            guard choice.citation == nil || choice.citation == position else { throw MemoryRetry.changed }
            guard let original = try self.fact(choice.id, project: receipt.project),
                  let fact = try self.currentClaim(original, at: now), !fact.evidence.isEmpty,
                  !receipt.session || (fact.trust != .proposal && fact.trust != .speculative) else {
                items.append(.init(id: position, status: .unavailable, fact: nil, conflicting: false))
                continue
            }
            let conflicting = try self.conflicts(fact)
            let status: MemoryReceiptCheck.Status
            if fact.id != choice.id {
                status = .replaced
            } else if conflicting != choice.conflicting {
                status = conflicting ? .newConflict : .clearedConflict
            } else if choice.lineDigest != nil, let line = try MemoryContext.checkedLine(fact, choice) {
                status = .current
                facts.append(fact)
                lines.append(line)
            } else {
                // Old receipts without line fingerprints cannot prove
                // that trust and rendered evidence are unchanged.
                status = .revised
            }
            items.append(.init(id: position, status: status, fact: fact, conflicting: conflicting))
        }
        let context = lines.isEmpty ? "" : ([MemoryContext.preamble] + lines).joined(separator: "\n")
        let remaining = MemoryBriefing(receipt: receipt, facts: facts, context: context)
        return try MemoryReceiptCheck(remaining: remaining, items: items, budget: budget)
    }
}
