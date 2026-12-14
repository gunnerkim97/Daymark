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
    var id: String { MemoryKey.make("o", factID, evidence.id) }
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

    init(fact: MemoryFact, choice: Choice, replacement: MemoryFact? = nil, changed: Date = Date()) {
        id = UUID()
        self.factID = fact.id
        self.evidenceVersion = fact.revision
        self.choice = choice
        self.replacementID = replacement?.id
        self.changed = changed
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
    let aliases: [String: [MemoryAlias]]
    let resolutions: [String: MemoryResolution]
    init(_ db: Database) throws {
        // Database.all returns newest first. A later correction wins.
        aliases = Dictionary(grouping: try db.all(MemoryAlias.self), by: \.entityID)
        resolutions = Dictionary(try db.all(MemoryResolution.self).map { ($0.factID, $0) }, uniquingKeysWith: { latest, _ in latest })
    }
    func adjusted(_ observation: MemoryObservation) -> MemoryObservation {
        guard !aliases.isEmpty else { return observation }
        var next = observation
        func apply(_ input: MemoryEntity) -> MemoryEntity {
            var item = input
            var names = input.aliases
            var seen = Set<String>()
            while seen.insert(item.id).inserted, let rules = aliases[item.id] {
                let local = rules.filter { $0.project == observation.project }
                guard let match = local.first(where: { $0.source == observation.evidence.source })
                        ?? local.first(where: { $0.source == nil }) else { break }
                names.append(item.name)
                let target = match.target
                // Keep an alias only when it occurs in an authorized observation.
                item = MemoryEntity(target.kind, target.name, key: target.id, aliases: names)
            }
            return item
        }
        next.subject = apply(observation.subject)
        next.object = apply(observation.object)
        return next
    }

    func combine(_ rows: [MemoryObservation]) -> MemoryFact? {
        guard !rows.isEmpty else { return nil }
        let ranked = rows.sorted { left, right in
            let a = left.evidence, b = right.evidence
            if a.trust != b.trust { return a.trust.priority > b.trust.priority }
            if a.recordedAt != b.recordedAt { return a.recordedAt > b.recordedAt }
            return a.id < b.id
        }
        let first = ranked[0]
        let id = first.factID
        let revision = MemoryKey.fingerprint(ranked.map(\.id).sorted().joined(separator: ","))
        let check = resolutions[id]
        if check?.choice == .forget { return nil }
        let decision = check?.evidenceVersion == revision ? check : nil
        var trust = first.evidence.trust
        var until = first.validUntil
        switch decision?.choice {
        case .confirm: trust = .confirmed
        case .reject: trust = .rejected
        case .replace: until = decision?.changed
        default: break
        }
        var used = Set<String>()
        let independent = ranked.map(\.evidence).filter { used.insert($0.source.key).inserted }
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
                          evidence: Array(independent.prefix(12)), evidenceCount: independent.count,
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
                         confidence: Double = 1, from: Date? = nil, until: Date? = nil, negated: Bool = false) {
        let relation = MemoryPredicate(rawValue: predicate)
        guard !subject.name.isEmpty, !object.name.isEmpty, relation.valid, !quote.isEmpty else { return }
        let evidence = MemoryEvidence(source: source, title: title, revision: revision, location: location,
                                      quote: String(quote.prefix(1_200)), method: method, trust: trust,
                                      confidence: min(1, max(0, confidence)), recordedAt: date)
        observations.append(MemoryObservation(subject: subject, predicate: relation, object: object,
                                               project: project, category: category, evidence: evidence,
                                               validFrom: from, validUntil: until, negated: negated))
    }
}
