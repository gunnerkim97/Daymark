import Foundation

extension MemoryService {
    private func validated(_ fact: MemoryFact, in store: MemoryCatalog) throws -> MemoryFact {
        guard let current = try store.fact(fact.id), current == fact else {
            throw DaymarkError("This evidence changed. Open the current version before reviewing it.")
        }
        return current
    }

    /// A review is a short compare-and-save on the main database. The
    /// derived store is never trusted to grant permission for a write.
    private func commitReview<T>(_ action: (MemoryCatalog) throws -> T) throws -> T {
        try requireDesktop()
        // Collect objects under the catalog snapshot first. Check the source
        // snapshot one last time inside BEGIN IMMEDIATE, then save.
        let (store, scan) = try withIndex { store, _, scan in (store, scan) }
        let value = try database.transaction {
            try authorize(scan)
            return try action(store)
        }
        _ = try synchronize()
        return value
    }

    public func review(_ fact: MemoryFact, as choice: MemoryResolution.Choice, replacement: MemoryFact? = nil) throws {
        try commitReview { store in
            let current = try validated(fact, in: store)
            if choice == .replace {
                guard let replacement, replacement.id != current.id, replacement.project == current.project,
                      replacement.trust.established, replacement.active(at: Date()) else {
                    throw DaymarkError("Choose a different, current and reviewed claim in this project.")
                }
                _ = try validated(replacement, in: store)
            } else if replacement != nil {
                throw DaymarkError("A replacement is only valid when superseding a relationship.")
            }
            var originals: [String]?
            if choice == .forget {
                let sql = """
                    SELECT DISTINCT origin,coalesce(json_extract(body,'$.originalFact'),fact),
                        json_extract(body,'$.evidence.source.kind'),json_extract(body,'$.evidence.source.id')
                    FROM observations WHERE fact=?
                    """
                var origins = Set<String>()
                try store.db.memoryQuery(sql, [current.id]) { row in
                    let identity = memoryText(row, 1)
                    origins.insert(MemoryKey.make("h", memoryText(row), identity))
                    if let id = UUID(uuidString: memoryText(row, 3)) {
                        let original = MemorySourceKey(kind: memoryText(row, 2), id: id)
                        origins.insert(MemoryKey.make("h", original.key, identity))
                    }
                }
                originals = origins.sorted()
            }
            try database.save(MemoryResolution(fact: current, choice: choice, replacement: replacement, originals: originals))
        }
    }

    private func subjectLink(for fact: MemoryFact, in store: MemoryCatalog, rules: MemoryRules) throws -> MemorySubjectLink {
        let name = fact.subject
        if let split = rules.ordered.first(where: {
            $0.source != nil && $0.project == fact.project && $0.target.id == name.id && rules.eligible[$0.id] != nil
        }), let link = try rules.splitOrigin(split, in: store) {
            return link
        }
        // The matching observation normally supplies the subject. A merge
        // can take its canonical spelling from a different record entirely.
        let sql = """
            SELECT kind,record FROM catalog WHERE origin IN (
                SELECT origin FROM aliasInputs WHERE entity=? AND project=? AND name=?
            ) ORDER BY origin LIMIT 1
            """
        var origin: MemorySourceKey?
        try store.db.memoryQuery(sql, [name.id, fact.projectCode, name.name]) { row in
            if let id = UUID(uuidString: memoryText(row, 1)) { origin = MemorySourceKey(kind: memoryText(row), id: id) }
        }
        if origin == nil {
            let rows = try store.read(MemoryObservation.self,
                "SELECT body FROM observations WHERE fact=? AND json_extract(body,'$.subject.name')=? ORDER BY id LIMIT 1",
                [fact.id, name.name])
            if let row = rows.first {
                origin = row.entryID.map { MemorySourceKey(kind: MemoryEntry.kind, id: $0) } ?? row.evidence.source
            }
        }
        guard let origin else { throw DaymarkError("The original subject is unavailable. Refresh this relationship.") }
        return MemorySubjectLink(origin: origin, entity: name.id, splitID: nil)
    }

    /// An explicit correction must differ in meaning. The earlier claim
    /// remains in history with the ID of its replacement.
    @discardableResult
    public func correct(_ fact: MemoryFact, object: String, details: String) throws -> MemoryEntry {
        try commitReview { store in
            let current = try validated(fact, in: store)
            let scope = try MemoryScope(database, access: access)
            guard scope.providers.contains(.statements) else { throw DaymarkError("Enable Memory entries to save a correction.") }
            let rules = try MemoryRules(database, store: store)
            var entry = try MemoryEntry(subject: current.subject.name, predicate: current.predicate.rawValue,
                                        object: object, category: current.category, details: details, projectID: current.project,
                                        starts: Date(), negated: current.negated)
            entry.copiedSubject = try subjectLink(for: current, in: store, rules: rules)
            guard MemoryKey.normalize(current.object.name) != MemoryKey.normalize(entry.object) else {
                throw DaymarkError("Choose a different value or simply confirm the existing one.")
            }
            try database.save(entry)
            var reader = MemorySourceReader(workspace: database, scope: scope)
            guard let raw = try database.memoryRow(.init(entry)), let projection = try reader.project(raw) else {
                throw DaymarkError("This correction cannot be indexed under the current permissions.")
            }
            guard let next = rules.combine(projection.observations.map(rules.adjusted)), next.id != current.id else {
                throw DaymarkError("The replacement is unavailable. Review your aliases and exclusions.")
            }
            try database.save(MemoryResolution(fact: current, choice: .replace, replacement: next))
            return entry
        }
    }

    @discardableResult
    public func merge(_ entity: MemoryEntity, into target: MemoryEntity, project: UUID? = nil) throws -> MemoryAlias {
        try commitReview { store in
            guard entity.id != target.id, entity.kind == target.kind, entity.kind != .value else {
                throw DaymarkError("Choose two distinct entities of the same kind.")
            }
            for item in [entity, target] {
                let facts = try store.read(MemoryFact.self,
                    "SELECT body FROM facts WHERE (subject=? OR object=?) AND project=? AND active=1 LIMIT 1",
                    [item.id, item.id, project?.uuidString ?? ""])
                guard let row = facts.first, [row.subject, row.object].contains(where: { $0.id == item.id && $0.name == item.name && $0.kind == item.kind }) else {
                    throw DaymarkError("Both names must still be present in this project.")
                }
            }
            // Never copy a source-derived name into a durable merge rule.
            let selected = MemoryEntity(target.kind, "", key: target.id)
            let alias = MemoryAlias(entityID: entity.id, project: project, source: nil, target: selected)
            try database.save(alias)
            return alias
        }
    }

    @discardableResult
    public func split(_ entity: MemoryEntity, in fact: MemoryFact, source: MemorySourceKey, name: String) throws -> MemoryAlias {
        try commitReview { store in
            let current = try validated(fact, in: store)
            let title = MemoryKey.clean(name)
            guard entity.kind != .value, [current.subject, current.object].contains(entity),
                  !title.isEmpty, title.count <= 160, MemoryScreen.allowed(title),
                  current.evidence.contains(where: { $0.source == source }) else {
                throw DaymarkError("Choose a current occurrence and enter a short, safe name for it.")
            }
            let target = MemoryEntity(entity.kind, title, key: MemoryKey.make("e", "split", UUID().uuidString))
            let rule = MemoryAlias(entityID: entity.id, project: current.project, source: source, target: target)
            try database.save(rule)
            return rule
        }
    }

    public func removeAlias(_ rule: MemoryAlias) throws {
        try commitReview { _ in
            guard try database.get(MemoryAlias.self, id: rule.id) == rule else { throw DaymarkError("This rule has already changed.") }
            try database.delete(MemoryAlias.self, id: rule.id)
        }
    }

    public func add(_ entry: MemoryEntry) throws {
        try database.transaction {
            let scope = try MemoryScope(database, access: access)
            guard scope.providers.contains(.statements) else { throw DaymarkError("Enable Memory entries first.") }
            guard entry.copiedSubject == nil else { throw DaymarkError("Use Correct on the current relationship.") }
            if access != .desktop {
                guard access == .tools, scope.policy.allowProposals, entry.method == .worker, entry.citation == nil,
                      try scope.selected(entry.projectID) == entry.projectID else {
                    throw DaymarkError("Outside workers can only submit proposals with explicit access.")
                }
            }
            if let id = entry.projectID {
                let key = MemorySourceKey(kind: Project.kind, id: id)
                guard scope.providers.contains(.projects), !scope.policy.exclusions.contains(key),
                      try database.get(Project.self, id: id) != nil else { throw DaymarkError("Choose an available project.") }
            }
            guard try database.get(MemoryEntry.self, id: entry.id) == nil else { throw DaymarkError("This entry is already saved.") }
            try database.save(entry)
            var reader = MemorySourceReader(workspace: database, scope: scope)
            guard let row = try database.memoryRow(.init(entry)), let projection = try reader.project(row),
                  projection.observations.count == 1, projection.project == entry.projectID else {
                throw DaymarkError("The source changed, access was removed or the text may contain a credential.")
            }
        }
    }

    public func remove(_ entry: MemoryEntry) throws {
        try commitReview { _ in
            guard try database.get(MemoryEntry.self, id: entry.id) == entry else {
                throw DaymarkError("This entry changed. Reopen it before removing it.")
            }
            try database.delete(MemoryEntry.self, id: entry.id)
        }
    }
}

/// A saved rule remains removable even when the current projection no
/// longer authorizes the displayed name. Never return a stored spelling.
public struct MemoryAliasSummary: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let project: UUID?
    public let split: Bool
    public let label: String?
    public let created: Date

    fileprivate init(_ rule: MemoryAlias, label: String?) {
        id = rule.id
        project = rule.project
        split = rule.source != nil
        self.label = label
        created = rule.created
    }
}

extension MemoryService {
    public func aliases(project: UUID? = nil) throws -> [MemoryAliasSummary] {
        try requireDesktop()
        return try withIndex { store, _, _ in
            let rules = try MemoryRules(database, store: store)
            let labels = try rules.labels(in: store)
            return rules.ordered.compactMap { rule in
                guard project == nil || rule.project == project else { return nil }
                return MemoryAliasSummary(rule, label: labels[rule.id])
            }
        }
    }

    public func removeAlias(_ alias: MemoryAliasSummary) throws {
        try commitReview { store in
            let rules = try MemoryRules(database, store: store)
            guard let rule = rules.ordered.first(where: { $0.id == alias.id }),
                  alias == MemoryAliasSummary(rule, label: try rules.labels(in: store)[rule.id]) else {
                throw DaymarkError("This rule changed. Review its current state before removing it.")
            }
            try database.delete(MemoryAlias.self, id: rule.id)
        }
    }
}
