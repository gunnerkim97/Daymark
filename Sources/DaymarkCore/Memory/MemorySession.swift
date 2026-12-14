import Foundation

/// A worker can leave a proposed handoff but never grant access to another
/// source, change preferences or certify its own account.
public struct MemoryHandoff: Record {
    public static let kind = "memoryHandoff"
    public let id: UUID
    public let closed: Date
    public let proposals: [UUID]
    let fingerprint: String
    /// Receipt positions supplied as background only. Never treated as citations.
    public internal(set) var startingPoints: [String: Int]? = nil
}

extension MemoryService {
    public func submit(subject: String, predicate: String, object: String, category: MemoryClass,
                       details: String = "", project: UUID? = nil, negated: Bool = false) throws -> MemoryEntry {
        guard access == .tools else { throw DaymarkError("Use the worker interface to submit a proposal.") }
        return try database.transaction {
            let scope = try MemoryScope(database, access: access)
            let proposal = try MemoryEntry(subject: subject, predicate: predicate, object: object, category: category,
                                           details: details, projectID: scope.selected(project), negated: negated, method: .worker)
            try add(proposal)
            return proposal
        }
    }

    /// One repeatable close per start receipt. The caller selects only the
    /// outcomes it wants to share. There is no transcript import.
    public func finish(session: UUID, subject: String, outcomes: [MemoryClass: String],
                       project: UUID? = nil, startingPoints: [MemoryClass: Int] = [:]) throws -> MemoryHandoff {
        guard access == .tools else { throw DaymarkError("Use the worker interface to finish a session.") }
        let (check, scan) = try withIndex { store, scope, scan in
            (try store.inspectReceipt(session, project: project, scope: scope, budget: .compact), scan)
        }
        let receipt = check.remaining.receipt
        guard receipt.session, !outcomes.isEmpty else {
            throw DaymarkError("Choose a session-start receipt and at least one concrete outcome.")
        }
        let keys = outcomes.keys.sorted { $0.rawValue < $1.rawValue }
        let original = MemoryKey.make("h", subject, keys.map { MemoryKey.make("o", $0.rawValue, outcomes[$0] ?? "") }.joined())
        let points = Dictionary(uniqueKeysWithValues: startingPoints.map { ($0.key.rawValue, $0.value) })
        let fingerprint = points.isEmpty ? original : MemoryKey.make("linked", original,
            points.keys.sorted().map { MemoryKey.make("b", $0, String(points[$0] ?? 0)) }.joined())
        return try database.transaction {
            try authorize(scan)
            let scope = try MemoryScope(database, access: access)
            guard scope.policy.allowProposals, scope.providers.contains(.statements),
                  try scope.selected(receipt.project) == receipt.project else {
                throw DaymarkError("Submitting memory proposals requires permission in Memory on this Mac.")
            }
            if let existing = try database.get(MemoryHandoff.self, id: session) {
                guard existing.fingerprint == fingerprint else {
                    throw DaymarkError("This session is already closed with different outcomes.")
                }
                return existing
            }
            for (category, position) in startingPoints {
                guard outcomes[category] != nil,
                      let item = check.items.first(where: { $0.id == position }),
                      item.status == .current, let fact = item.fact, fact.project == receipt.project,
                      fact.active(at: Date()), !item.conflicting else {
                    throw DaymarkError("Choose an unchanged, undisputed line in this session’s project and a matching outcome.")
                }
            }
            var proposals = [UUID]()
            for key in keys {
                let relation: String = switch key {
                case .decision: "decided"
                case .preference: "prefers"
                case .negative: "failed_because"
                case .procedural: "works_by"
                case .semantic: "learned"
                case .prospective: "plans_to"
                case .episodic: "accomplished"
                }
                let value = outcomes[key] ?? ""
                let entry = try MemoryEntry(subject: subject, predicate: relation, object: value, category: key,
                                            projectID: receipt.project, method: .worker, runID: receipt.run)
                try add(entry)
                proposals.append(entry.id)
            }
            var saved = MemoryHandoff(id: session, closed: MemoryKey.second(Date()), proposals: proposals, fingerprint: fingerprint)
            saved.startingPoints = points.isEmpty ? nil : points
            try database.save(saved)
            return saved
        }
    }
}
