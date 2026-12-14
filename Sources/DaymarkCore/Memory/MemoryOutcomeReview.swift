import Foundation

/// A read of currently authorized worker proposals grouped by closing receipt.
/// The worker's selected starting point provides context only. It is never
/// appended to an outcome as evidence and cannot certify a proposal.
public struct MemoryOutcomeReview: Sendable, Equatable {
    public struct Item: Identifiable, Sendable, Equatable {
        public let id: UUID
        public let fact: MemoryFact
        public let conflicts: Bool
        public let singleSource: Bool
        public let background: MemoryReceiptCheck.Item?
        public var canReview: Bool {
            singleSource && fact.method == .worker && fact.trust == .proposal && fact.supersededBy == nil
        }
        public var canConfirm: Bool {
            canReview && !conflicts && !fact.negated && (background.map {
                $0.status == .current && $0.fact != nil && !$0.conflicting
            } ?? true)
        }
    }
    public let session: UUID
    public let project: UUID?
    public let closed: Date
    public let items: [Item]
    public let unavailable: Int
    public var pending: Int { items.filter { $0.fact.trust == .proposal }.count }

    public enum Choice: String, Sendable {
        case confirm, reject
    }
}

extension MemoryService {
    /// Mark a page of history in one catalog read. A receipt can outlive
    /// its proposals. Check for a visible source before showing a marker.
    public func sessionsWithOutcomes(_ ids: [UUID], project: UUID? = nil) throws -> Set<UUID> {
        try requireDesktop()
        guard ids.count <= 60 else { throw DaymarkError("Check one history page at a time.") }
        if ids.isEmpty { return [] }
        return try withIndex { store, scope, _ in
            guard scope.providers.contains(.statements) else { return [] }
            let project = try scope.selected(project)
            var found = Set<UUID>()
            for id in Set(ids) {
                guard let close = try database.get(MemoryHandoff.self, id: id),
                      close.id == id, close.proposals.count <= MemoryClass.allCases.count,
                      let receipt = try store.read(MemoryReceipt.self, "SELECT body FROM receipts WHERE id=?",
                                                   [id.uuidString]).first, receipt.session, receipt.id == id,
                      project == nil || receipt.project == project else { continue }
                for entry in close.proposals {
                    let key = MemorySourceKey(kind: MemoryEntry.kind, id: entry)
                    guard !scope.policy.exclusions.contains(key) else { continue }
                    let sql = "SELECT 1 FROM observations o JOIN facts f ON o.fact=f.id WHERE o.origin=? AND f.project=? LIMIT 1"
                    if try store.count(sql, [key.key, receipt.project?.uuidString ?? ""]) > 0 {
                        found.insert(id)
                        break
                    }
                }
            }
            return found
        }
    }

    public func outcomes(session: UUID, project: UUID? = nil) throws -> MemoryOutcomeReview? {
        try requireDesktop()
        return try withIndex { store, scope, _ in
            try outcomes(in: store, scope: scope, session: session, project: project)
        }
    }

    private func outcomes(in store: MemoryCatalog, scope: MemoryScope, session: UUID,
                          project: UUID?) throws -> MemoryOutcomeReview? {
        guard scope.providers.contains(.statements),
              let close = try database.get(MemoryHandoff.self, id: session) else { return nil }
        let summary = try store.inspectReceipt(session, project: project, scope: scope, budget: .compact)
        let receipt = summary.remaining.receipt
        guard receipt.session, close.id == session, close.proposals.count <= MemoryClass.allCases.count,
              Set(close.proposals).count == close.proposals.count else {
            throw DaymarkError("This session does not have a usable handoff.")
        }
        var items = [MemoryOutcomeReview.Item]()
        for id in close.proposals {
            let key = MemorySourceKey(kind: MemoryEntry.kind, id: id)
            // Read through the catalog, even if the original entry still
            // exists in SQLite. Forgotten or excluded items have no preview.
            guard !scope.policy.exclusions.contains(key),
                  let factID = try store.values("SELECT fact FROM observations WHERE origin=? LIMIT 1", [key.key]).first,
                  let fact = try store.fact(factID, project: receipt.project), fact.project == receipt.project else { continue }
            let reference = close.startingPoints?[fact.category.rawValue]
            let link: MemoryReceiptCheck.Item?
            if let reference {
                if let item = summary.items.first(where: { $0.id == reference }),
                   item.fact?.project == receipt.project {
                    link = item
                } else {
                    link = .init(id: reference, status: .unavailable, fact: nil, conflicting: false)
                }
            } else { link = nil }
            let sole = fact.evidenceCount == 1 && fact.evidence.first?.source == key &&
                fact.evidence.first?.method == .worker
            items.append(.init(id: id, fact: fact, conflicts: try store.conflicts(fact),
                               singleSource: sole, background: link))
        }
        guard !items.isEmpty else { return nil }
        return .init(session: session, project: receipt.project, closed: close.closed,
                     items: items, unavailable: close.proposals.count - items.count)
    }

    /// Save only decisions for the exact visible group. All rows use current
    /// trust and evidence. A change anywhere in the group invalidates the edit.
    public func reviewOutcomes(_ original: MemoryOutcomeReview,
                               choices: [UUID: MemoryOutcomeReview.Choice]) throws {
        try requireDesktop()
        guard !choices.isEmpty, choices.count <= MemoryClass.allCases.count else {
            throw DaymarkError("Choose at least one proposed outcome.")
        }
        let (resolutions, scan, close, transition) = try withIndex { store, scope, scan in
            guard let current = try outcomes(in: store, scope: scope, session: original.session, project: original.project),
                  current == original, let close = try database.get(MemoryHandoff.self, id: original.session) else {
                throw DaymarkError("The session or its evidence changed. Review it again.")
            }
            var rows = [MemoryResolution]()
            for (id, choice) in choices {
                guard let item = current.items.first(where: { $0.id == id }), item.canReview,
                      choice != .confirm || item.canConfirm, item.fact.active(at: Date()) else {
                    throw DaymarkError("Review this claim in Evidence. No outcomes were saved.")
                }
                rows.append(MemoryResolution(fact: item.fact, choice: choice == .confirm ? .confirm : .reject))
            }
            return (rows, scan, close, try store.state()?.nextChange)
        }
        try database.transaction {
            try authorize(scan)
            guard transition.map({ $0 > Date() }) ?? true,
                  try database.get(MemoryHandoff.self, id: close.id) == close else {
                throw MemoryRetry.changed
            }
            for row in resolutions { try database.save(row) }
        }
    }
}
