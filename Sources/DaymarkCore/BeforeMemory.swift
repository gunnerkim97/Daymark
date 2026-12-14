import Foundation

/// Only short-lived values. Read the current catalog instead of constructing a
/// second store of facts, source text, permissions or claim resolutions.
struct BeforeAuthorization: Sendable {
    let scan: MemoryScan?
    let validUntil: Date?
    let allowed: Set<UUID>
    // A batch may include more than one rule pointing at the same fact.
    // A valid rule in one project cannot authorize another project's copy.
    struct Binding: Hashable, Sendable {
        let project: UUID?
        let reference: BeforeReference
    }
    let passages: [Binding: BeforePassage]

    func passage(for rule: BeforeRule) -> BeforePassage? {
        guard let reference = rule.instruction.reference else { return nil }
        return passages[Binding(project: rule.projectID, reference: reference)]
    }

    static let none = Self(scan: nil, validUntil: nil, allowed: [], passages: [:])

    func validate(_ database: Database) throws {
        guard let scan else { return }
        guard validUntil.map({ Date() < $0 }) ?? true else { throw MemoryRetry.changed }
        try MemoryService(database: database).authorize(scan)
    }
}

public struct BeforeChoices: Sendable {
    public let passages: [BeforePassage]
    public let validUntil: Date?
    public let nextOffset: Int?
}

extension BeforeService {
    /// A project-less task cannot see every project. Constrain the actual query
    /// to the exact project code and verify the observation again at selection.
    public func choices(for task: WorkItem, offset: Int = 0) throws -> BeforeChoices {
        guard !task.isDone, offset >= 0 else { throw changed }
        let switches = try access()
        try switches.requireProject(task.projectID, database: database)
        guard switches.memory, !Self.privateText(task) else { throw blocked }
        if let project = task.projectID,
           let name = try database.get(Project.self, id: project)?.name,
           !MemoryScreen.allowed(name) { throw blocked }
        return try MemoryService(database: database).withIndex { store, _, _ in
            guard try database.get(WorkItem.self, id: task.id) == task,
                  try eligible(task.id, project: task.projectID, in: store) else { throw blocked }
            let sql = """
                SELECT body FROM facts WHERE project=? AND active=1 AND trust='confirmed'
                    AND category IN ('procedural','negative') ORDER BY updated DESC,id LIMIT ? OFFSET ?
                """
            let facts = try store.read(MemoryFact.self, sql, [task.projectID?.uuidString ?? "", "31", String(offset)])
            let approvals = try confirmations(for: Set(facts.map(\.id)))
            let next = try store.state()?.nextChange
            var choices = [BeforePassage]()
            for fact in facts.prefix(30) {
                choices += try passages(fact, approvals: approvals, store: store)
            }
            guard next.map({ Date() < $0 }) ?? true else { throw MemoryRetry.changed }
            return BeforeChoices(passages: choices, validUntil: next,
                                 nextOffset: facts.count > 30 ? offset + 30 : nil)
        }
    }

    func resolve(_ rules: [BeforeRule], targets: [UUID: WorkItem]) throws -> BeforeAuthorization {
        let links = rules.compactMap { $0.instruction.reference }
        guard !links.isEmpty else { return .none }
        return try MemoryService(database: database).withIndex { store, _, scan in
            let ids = Set(links.map(\.factID))
            let approvals = try confirmations(for: ids)
            var found = [BeforeAuthorization.Binding: BeforePassage]()
            for id in ids {
                guard let fact = try store.fact(id),
                      rules.contains(where: { $0.projectID == fact.project && $0.instruction.reference?.factID == id })
                else { continue }
                for value in try passages(fact, approvals: approvals, store: store) {
                    found[.init(project: fact.project, reference: value.reference)] = value
                }
            }
            var permitted = Set<UUID>()
            let projectIDs = Set(targets.values.compactMap(\.projectID))
            let privateProjects = try Set(projectIDs.filter {
                guard let name = try database.get(Project.self, id: $0)?.name else { return true }
                return !MemoryScreen.allowed(name)
            })
            for (id, task) in targets {
                guard !Self.privateText(task), task.projectID.map(privateProjects.contains) != true else { continue }
                if try eligible(id, project: task.projectID, in: store) { permitted.insert(id) }
            }
            return BeforeAuthorization(scan: scan, validUntil: try store.state()?.nextChange,
                                       allowed: permitted, passages: found)
        }
    }

    private func eligible(_ task: UUID, project: UUID?, in store: MemoryCatalog) throws -> Bool {
        // A key can remain in the catalog after its last eligible assertion
        // vanishes. Requiring an occurrence excludes these bookkeeping rows.
        let query = "SELECT 1 FROM catalog WHERE origin=? AND project=? AND occurrences>0 LIMIT 1"
        let scope = project?.uuidString ?? ""
        let key = MemorySourceKey(kind: WorkItem.kind, id: task)
        return try store.count(query, [key.key, scope]) == 1
    }

    private func confirmations(for ids: Set<String>) throws -> [String: MemoryResolution] {
        guard !ids.isEmpty else { return [:] }
        // The newest review wins. A new confirmation must be selected afresh,
        // even if the rejected version was later restored byte for byte.
        var result = [String: MemoryResolution]()
        for item in try database.all(MemoryResolution.self) where ids.contains(item.factID) && result[item.factID] == nil {
            result[item.factID] = item
            if result.count == ids.count { break }
        }
        return result
    }

    private func passages(_ fact: MemoryFact, approvals: [String: MemoryResolution],
                          store: MemoryCatalog) throws -> [BeforePassage] {
        guard fact.category == .negative || fact.category == .procedural,
              fact.trust == .confirmed, fact.active(at: Date()), fact.supersededBy == nil,
              let review = approvals[fact.id], review.choice == .confirm, review.evidenceVersion == fact.revision,
              try !store.conflicts(fact), MemoryExtraction.safeText(fact.statement),
              MemoryScreen.allowed(fact.statement) else { return [] }
        return fact.evidence.compactMap { evidence in
            guard !evidence.quote.isEmpty,
                  [evidence.title, evidence.location, evidence.quote].allSatisfy({
                      MemoryExtraction.safeText($0) && MemoryScreen.allowed($0)
                  }) else { return nil }
            let key = BeforeReference(factID: fact.id, revision: fact.revision,
                                      evidenceID: evidence.id, confirmationID: review.id)
            return BeforePassage(reference: key, statement: fact.statement, category: fact.category,
                                 title: evidence.title, location: evidence.location,
                                 quote: evidence.quote, validUntil: fact.validUntil)
        }
    }
}
