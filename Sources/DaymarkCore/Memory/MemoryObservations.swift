import Foundation

/// One occurrence in one version of a source. Aggregate equal, independently
/// sourced claims only within the same project and validity interval.
struct MemoryObservation: Codable, Sendable, Equatable {
    var subject: MemoryEntity
    let predicate: MemoryPredicate
    var object: MemoryEntity
    let project: UUID?
    let category: MemoryClass
    let evidence: MemoryEvidence
    let validFrom: Date?
    let validUntil: Date?
    let negated: Bool
    // Separate proposals can cite the same passage. Keep the originating
    // entry distinct without counting it as another independent source.
    var entryID: UUID?
    var entryRevision: String?
    var linked: Bool?
    var originalFact: String?
    var id: String {
        guard let entryID else { return MemoryKey.make("o", factID, evidence.id) }
        return MemoryKey.make("o", factID, evidence.id, entryID.uuidString)
    }

    /// A linked record can be renamed without editing the citing record.
    /// Previously direct, unaliased observations retain their review keys.
    var reviewKey: String {
        guard linked == true || entryRevision != nil || !subject.aliases.isEmpty || !object.aliases.isEmpty else { return id }
        return MemoryKey.make("v", id, subject.name, object.name, evidence.title, entryRevision ?? "",
                              subject.aliases.joined(separator: "\0"), object.aliases.joined(separator: "\0"))
    }
    var factID: String {
        let first = validFrom.map { String(Int64($0.timeIntervalSince1970)) } ?? ""
        let last = validUntil.map { String(Int64($0.timeIntervalSince1970)) } ?? ""
        return MemoryKey.make("f", subject.id, predicate.rawValue, object.id, project?.uuidString ?? "",
                              first, last, negated ? "no" : "yes")
    }
}

public struct MemoryResolution: Record {
    public static let kind = "memoryResolution"
    public enum Choice: String, Codable, Sendable, CaseIterable {
        case confirm, reject, replace, forget
    }
    public let id: UUID
    public let factID: String
    public let evidenceVersion: String
    public let choice: Choice
    public let replacementID: String?
    public let changed: Date
    /// Source-specific identities contributing to a forgotten relationship.
    let originals: [String]?

    init(fact: MemoryFact, choice: Choice, replacement: MemoryFact? = nil, changed: Date = Date(),
         originals: [String]? = nil) {
        id = UUID()
        self.factID = fact.id
        self.evidenceVersion = fact.revision
        self.choice = choice
        self.replacementID = replacement?.id
        self.changed = changed
        self.originals = originals
    }
}

/// Alias decisions have an explicit project scope. A source-specific rule
/// separates an ambiguous occurrence from other uses of the same name.
public struct MemoryAlias: Record {
    public static let kind = "memoryAlias"
    public let id: UUID
    public let entityID: String
    public let project: UUID?
    public let source: MemorySourceKey?
    public let target: MemoryEntity
    public let created: Date

    init(entityID: String, project: UUID?, source: MemorySourceKey?, target: MemoryEntity, now: Date = Date()) {
        self.id = UUID()
        self.entityID = entityID
        self.project = project
        self.source = source
        self.target = target
        self.created = MemoryKey.second(now)
    }
}

struct MemoryRules: Sendable {
    let ordered: [MemoryAlias]
    let aliases: [String: [MemoryAlias]]
    let involved: Set<String>
    let resolutions: [String: MemoryResolution]
    let originReviews: [String: MemoryOriginReview]
    let forgottenOrigins: Set<String>
    private(set) var eligible = [UUID: MemoryEntity]()

    init(_ db: Database, store: MemoryCatalog) throws {
        // Database.all returns newest first. A later correction wins.
        ordered = try db.all(MemoryAlias.self)
        aliases = Dictionary(grouping: ordered, by: \.entityID)
        involved = Set(aliases.keys).union(ordered.map { $0.target.id })
        originReviews = Dictionary(try db.all(MemoryOriginReview.self).map { ($0.factID, $0) }, uniquingKeysWith: { latest, _ in latest })
        resolutions = Dictionary(try db.all(MemoryResolution.self).map { ($0.factID, $0) }, uniquingKeysWith: { latest, _ in latest })
        forgottenOrigins = Set(resolutions.values.filter { $0.choice == .forget }.flatMap { $0.originals ?? [] })
        _ = try refresh(in: store)
    }

    private func rule(_ entity: String, project: UUID?, source: String) -> MemoryAlias? {
        guard let local = aliases[entity] else { return nil }
        return local.first { $0.project == project && $0.source?.key == source }
            ?? local.first { $0.project == project && $0.source == nil }
    }

    private func chain(_ start: String, project: UUID?, source: String, resolvingSplits: Bool = false) -> [MemoryAlias] {
        guard aliases[start] != nil else { return [] }
        var result = [MemoryAlias]()
        var seen = Set<String>()
        var entity = start
        while seen.insert(entity).inserted, let alias = rule(entity, project: project, source: source),
              eligible[alias.id] != nil || (resolvingSplits && alias.source != nil) {
            result.append(alias)
            entity = alias.target.id
        }
        return result
    }

    /// Only the pre-merge, authorized projection may supply a spelling.
    /// In particular an alias cannot serve as evidence of its own target.
    mutating func refresh(in store: MemoryCatalog) throws -> Set<String> {
        guard !ordered.isEmpty else { return [] }
        let previous = eligible
        eligible.removeAll(keepingCapacity: true)
        var pending = [MemoryAlias]()
        var splits = [String: MemoryAlias]()
        var inputs = [(String, UUID?, String)]()
        for alias in ordered {
            let scope = alias.project?.uuidString ?? ""
            if let source = alias.source {
                splits[alias.target.id] = alias
                let sql = "SELECT DISTINCT entity FROM aliasInputs WHERE source=? AND project=?"
                inputs += try store.values(sql, [source.key, scope]).map { ($0, alias.project, source.key) }
                continue
            }
            let target = alias.target
            let sql = "SELECT name FROM aliasInputs WHERE entity=? AND project=? AND kind=? ORDER BY origin LIMIT 1"
            if let name = try store.values(sql, [target.id, scope, target.kind.rawValue]).first {
                eligible[alias.id] = MemoryEntity(target.kind, name, key: target.id)
            } else {
                pending.append(alias)
            }
        }

        // A human split can itself be a merge target. Follow only chains
        // rooted at a real occurrence in the chosen source and project.
        var count: Int
        repeat {
            count = eligible.count
            for (start, project, source) in inputs {
                let path = chain(start, project: project, source: source, resolvingSplits: true)
                for split in path where split.source != nil { eligible[split.id] = split.target }
            }
            for merge in pending where eligible[merge.id] == nil {
                if let split = splits[merge.target.id], split.project == merge.project, split.target.kind == merge.target.kind {
                    eligible[merge.id] = eligible[split.id]
                }
            }
        } while eligible.count > count
        // Only origins entering a changed rule (possibly through an earlier
        // merge) need a second pass. Unrelated aliases stay untouched.
        var affected = Set(ordered.filter { previous[$0.id] != eligible[$0.id] }.map(\.entityID))
        if affected.isEmpty { return [] }
        repeat {
            count = affected.count
            for alias in ordered where affected.contains(alias.target.id) { affected.insert(alias.entityID) }
        } while affected.count > count
        return affected
    }

    /// UI labels require both a permitted target and a current application
    /// to an original name. Dormant and shadowed rules remain removable.
    func labels(in store: MemoryCatalog) throws -> [UUID: String] {
        guard !eligible.isEmpty else { return [:] }
        var result = [UUID: String]()
        let field = ordered.contains { $0.source != nil } ? "source" : "''"
        try store.db.memoryQuery("SELECT DISTINCT entity,project," + field + " FROM aliasInputs") { row in
            let path = chain(memoryText(row), project: UUID(uuidString: memoryText(row, 1)), source: memoryText(row, 2))
            for rule in path { result[rule.id] = eligible[rule.id]?.name }
        }
        return result
    }

    func splitOrigin(_ split: MemoryAlias, in store: MemoryCatalog) throws -> MemorySubjectLink? {
        guard let source = split.source else { return nil }
        let sql = """
            SELECT c.kind,c.record,a.entity FROM aliasInputs a JOIN catalog c ON c.origin=a.origin
            WHERE a.source=? AND a.project=? ORDER BY a.origin,a.entity
            """
        var result: MemorySubjectLink?
        try store.db.memoryQuery(sql, [source.key, split.project?.uuidString ?? ""]) { row in
            let entity = memoryText(row, 2)
            guard result == nil, let id = UUID(uuidString: memoryText(row, 1)),
                  chain(entity, project: split.project, source: source.key).contains(split) else { return }
            result = MemorySubjectLink(origin: .init(kind: memoryText(row), id: id), entity: entity, splitID: split.id)
        }
        return result
    }

    /// A proposed entry has its own row identity, but its original passage
    /// can outlive the proposal. Match that passage again on resubmission.
    /// An independently sourced split with the same name remains eligible.
    func forgotSource(_ row: MemoryObservation, origin: MemorySourceKey? = nil) -> Bool {
        guard !forgottenOrigins.isEmpty else { return false }
        let identity = row.originalFact ?? row.factID
        let original = row.evidence.source
        if forgottenOrigins.contains(MemoryKey.make("h", original.key, identity)) { return true }
        guard let origin, origin != original else { return false }
        return forgottenOrigins.contains(MemoryKey.make("h", origin.key, identity))
    }

    func adjusted(_ observation: MemoryObservation) -> MemoryObservation {
        guard aliases[observation.subject.id] != nil || aliases[observation.object.id] != nil else { return observation }
        var next = observation
        func apply(_ input: MemoryEntity) -> MemoryEntity {
            var item = input
            var names = input.aliases
            for match in chain(input.id, project: observation.project, source: observation.evidence.source.key) {
                guard let target = eligible[match.id], target.kind == input.kind else { break }
                names.append(item.name)
                item = MemoryEntity(target.kind, target.name, key: target.id, aliases: names)
            }
            return item
        }
        next.subject = apply(observation.subject)
        next.object = apply(observation.object)
        if next.subject.id != observation.subject.id || next.object.id != observation.object.id {
            next.originalFact = observation.factID
        }
        return next
    }

    func combine(_ rows: [MemoryObservation]) -> MemoryFact? {
        guard !rows.isEmpty else { return nil }
        let ranked = rows.sorted { left, right in
            let a = left.evidence, b = right.evidence
            if a.trust != b.trust { return a.trust.priority > b.trust.priority }
            if a.recordedAt != b.recordedAt { return a.recordedAt > b.recordedAt }
            if a.id != b.id { return a.id < b.id }
            return left.id < right.id
        }
        let first = ranked[0]
        let id = first.factID
        let revision = MemoryKey.fingerprint(ranked.map(\.reviewKey).sorted().joined(separator: ","))
        let check = resolutions[id]
        if check?.choice == .forget { return nil }
        let decision = check?.evidenceVersion == revision ? check : nil
        var trust = first.evidence.trust
        var until = first.validUntil
        switch decision?.choice {
        case .confirm: trust = .confirmed
        case .reject: trust = .rejected
        case .replace:
            if let date = decision?.changed { until = min(until ?? date, date) }
        default: break
        }
        var used = Set<String>()
        let records = ranked.map(\.evidence).filter { used.insert($0.source.key).inserted }
        func entity(_ key: KeyPath<MemoryObservation, MemoryEntity>) -> MemoryEntity {
            let initial = first[keyPath: key]
            let variants = ranked.flatMap { value -> [String] in
                let item = value[keyPath: key]
                return [item.name] + item.aliases
            }
            return MemoryEntity(initial.kind, initial.name, key: initial.id, aliases: variants)
        }
        return MemoryFact(id: id, subject: entity(\.subject), predicate: first.predicate, object: entity(\.object),
                          project: first.project, category: first.category, trust: trust,
                          confidence: trust == .confirmed ? 1 : first.evidence.confidence, method: first.evidence.method,
                          evidence: Array(records.prefix(12)), evidenceCount: records.count,
                          origins: summary(for: id, rows: rows),
                          validFrom: first.validFrom, validUntil: until, supersededBy: decision?.replacementID,
                          negated: first.negated, updated: ranked.map(\.evidence.recordedAt).max() ?? first.evidence.recordedAt,
                          revision: revision)
    }
}

struct MemorySourceRow: Sendable {
    let key: MemorySourceKey
    let sequence: Int64
    let data: Data
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try Database.decoder().decode(type, from: data) }
}

struct SourceProjection {
    let source: MemorySourceKey
    let revision: String
    let title: String
    let project: UUID?
    let date: Date
    var observations = [MemoryObservation]()
    var dependencies = Set<String>()

    init(_ raw: MemorySourceRow, title: String, project: UUID?, date: Date) {
        self.source = raw.key
        self.revision = MemoryKey.digest(raw.data)
        self.title = String(title.prefix(240))
        self.project = project
        self.date = date
    }

    mutating func append(_ subject: MemoryEntity, _ predicate: String, _ object: MemoryEntity,
                         _ category: MemoryClass, _ location: String, _ quote: String,
                         trust: MemoryTrust = .confirmed, method: MemoryOrigin = .deterministic,
                         confidence: Double = 1, from: Date? = nil, until: Date? = nil, negated: Bool = false,
                         linkedName: Bool = false) {
        let relation = MemoryPredicate(rawValue: predicate)
        guard !subject.name.isEmpty, !object.name.isEmpty, relation.valid, !quote.isEmpty else { return }
        let evidence = MemoryEvidence(source: source, title: title, revision: revision, location: location,
                                      quote: String(quote.prefix(1_200)), method: method, trust: trust,
                                      confidence: min(1, max(0, confidence)), recordedAt: date)
        observations.append(MemoryObservation(subject: subject, predicate: relation, object: object,
                                               project: project, category: category, evidence: evidence,
                                               validFrom: from, validUntil: until, negated: negated,
                                               linked: linkedName || source.kind == RoutineRun.kind ? true : nil))
    }
}
