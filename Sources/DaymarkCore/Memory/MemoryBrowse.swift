import Foundation

public struct MemoryNeighbor: Codable, Sendable, Equatable, Identifiable {
    public let fact: MemoryFact
    public let match: MemoryHit
    public var id: String { fact.id }
}

public enum MemoryFilter: String, CaseIterable, Sendable, Codable {
    case all, current, former, pending, upcoming
}

extension MemoryCatalog {
    func exact(_ query: String, project: UUID?, phrases: Bool) throws -> [String] {
        let title = MemoryKey.normalize(query)
        var terms = Set([title])
        if phrases {
            let words = title.split { !$0.isLetter && !$0.isNumber && $0 != "-" }.prefix(32)
            let list = Array(words)
            for i in list.indices {
                for j in (i + 1)...min(i + 5, list.count) {
                    let term = list[i..<j].joined(separator: " ")
                    if term.count > 1 { terms.insert(term) }
                }
            }
        }
        let parameters = terms.map { _ in "?" }.joined(separator: ",")
        var sql = "SELECT DISTINCT entity FROM names WHERE spelling IN (\(parameters))"
        var values = Array(terms)
        if let project { sql += " AND project=?"; values.append(project.uuidString) }
        return try self.values(sql + " ORDER BY entity LIMIT 128", values)
    }

    func conflicts(_ fact: MemoryFact) throws -> Bool {
        guard fact.active(at: Date()) else { return false }
        let query = """
            SELECT 1 FROM facts WHERE subject=? AND project=? AND predicate=? AND active=1 AND id<>?
             AND ((object=? AND negated<>?) OR (exclusive=1 AND object<>? AND negated=0 AND ?='0')) LIMIT 1
            """
        let sign = fact.negated ? "1" : "0"
        return try count(query, [fact.subject.id, fact.projectCode, fact.predicate.rawValue, fact.id,
                                 fact.object.id, sign, fact.object.id, sign]) == 1
    }

    func matched(_ hits: [MemoryHit], project: UUID?) throws -> [MemoryNeighbor] {
        let claims = try facts(hits.map(\.id), project: project)
        let byID = Dictionary(uniqueKeysWithValues: claims.map { ($0.id, $0) })
        let now = Date()
        return hits.compactMap { hit in
            guard let fact = byID[hit.id], fact.active(at: now) else { return nil }
            return MemoryNeighbor(fact: fact, match: hit)
        }
    }
}

extension MemoryService {
    public func fact(_ id: String, project: UUID? = nil) throws -> MemoryFact {
        try withIndex { store, scope, _ in
            guard let result = try store.fact(id, project: scope.selected(project)) else {
                throw DaymarkError("This relationship is unavailable. Refresh memory or review its source.")
            }
            return result
        }
    }

    public func timeline(project: UUID? = nil, entity: String? = nil, category: MemoryClass? = nil,
                         filter: MemoryFilter = .all, limit: Int = 60, offset: Int = 0) throws -> [MemoryFact] {
        try withIndex { store, scope, _ in
            var sql = "SELECT body FROM facts WHERE 1=1"
            var args = [String]()
            if let project = try scope.selected(project) { sql += " AND project=?"; args.append(project.uuidString) }
            if let entity { sql += " AND (subject=? OR object=?)"; args += [entity, entity] }
            if let category { sql += " AND category=?"; args.append(category.rawValue) }
            switch filter {
            case .current: sql += " AND active=1"
            case .former: sql += " AND active=0 AND changeAt IS NULL"
            case .upcoming: sql += " AND active=0 AND changeAt IS NOT NULL AND trust!='rejected'"
            case .pending: sql += " AND active=1 AND trust IN ('inference','proposal','speculative')"
            case .all: break
            }
            args += [String(min(500, max(1, limit))), String(max(0, offset))]
            return try store.read(MemoryFact.self, sql + " ORDER BY updated DESC,id LIMIT ? OFFSET ?", args)
        }
    }

    public func entities(named name: String, project: UUID? = nil) throws -> [MemoryEntity] {
        try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            var entities = [MemoryEntity]()
            for id in try store.exact(name, project: project, phrases: false) {
                var sql = "SELECT body FROM facts WHERE (subject=? OR object=?) AND active=1"
                var params = [id, id]
                if let project { sql += " AND project=?"; params.append(project.uuidString) }
                if let fact = try store.read(MemoryFact.self, sql + " LIMIT 1", params).first {
                    entities.append(fact.subject.id == id ? fact.subject : fact.object)
                }
            }
            return entities
        }
    }

    public func evidence(_ id: String, revision: String? = nil, project: UUID? = nil,
                         limit: Int = 12, offset: Int = 0) throws -> [MemoryEvidence] {
        try withIndex { store, scope, _ in
            guard let fact = try store.fact(id, project: scope.selected(project)),
                  revision == nil || revision == fact.revision else {
                throw DaymarkError("That citation changed or is unavailable. Retrieve it again.")
            }
            return try store.evidenceRows(id, limit: limit, offset: offset)
        }
    }

    /// Resolve only an original, unchanged row. Never shift numbering to
    /// fill a gap left by removal, or follow a correction without review.
    public func citation(receipt: UUID, position: Int, project: UUID? = nil,
                         limit: Int = 12, offset: Int = 0) throws -> MemoryCitation {
        let error = DaymarkError("This citation is unavailable or has changed. Check the briefing again.")
        guard (1...60).contains(position) else { throw error }
        return try withIndex { store, scope, _ in
            let check = try store.inspectReceipt(receipt, project: project, scope: scope, budget: .compact)
            guard let item = check.items.first(where: { $0.id == position }),
                  item.status == .current, let fact = item.fact else { throw error }
            let rows = try store.evidenceRows(fact.id, limit: limit, offset: offset)
            guard try store.state()?.nextChange.map({ $0 > Date() }) ?? true else { throw MemoryRetry.changed }
            return MemoryCitation(fact: fact, conflicting: item.conflicting, evidence: rows)
        }
    }

    public func contradictions(project: UUID? = nil, limit: Int = 40, offset: Int = 0) throws -> [MemoryConflict] {
        try withIndex { store, scope, _ in
            var sql = """
                SELECT a.id,b.id FROM facts a INDEXED BY endpoints JOIN facts b INDEXED BY endpoints
                ON b.subject=a.subject AND b.project=a.project AND b.predicate=a.predicate AND a.id<b.id
                WHERE a.active=1 AND b.active=1 AND
                ((a.object=b.object AND a.negated<>b.negated) OR
                 (a.exclusive=1 AND a.object<>b.object AND a.negated=0 AND b.negated=0))
                """
            var args = [String]()
            let project = try scope.selected(project)
            if let project { sql += " AND a.project=?"; args.append(project.uuidString) }
            var result = [MemoryConflict]()
            args += [String(min(150, max(1, limit))), String(max(0, offset))]
            try store.db.memoryQuery(sql + " ORDER BY a.updated DESC,a.id,b.id LIMIT ? OFFSET ?", args) { row in
                guard let a = try store.fact(memoryText(row), project: project),
                      let b = try store.fact(memoryText(row, 1), project: project) else { return }
                let reason = a.negated != b.negated ? "One source denies the relationship." : "Two current values need review."
                result.append(MemoryConflict(id: MemoryKey.make("c", a.id, b.id), first: a, second: b, reason: reason))
            }
            return result
        }
    }

    public func expand(_ entityID: String, project: UUID? = nil, hops: Int = 1, limit: Int = 30) throws -> [MemoryNeighbor] {
        try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            let hits = try store.index.search("", seeds: [entityID], project: project?.uuidString, hops: hops, limit: limit)
            return try store.matched(hits, project: project)
        }
    }

    public func path(from start: String, to end: String, project: UUID? = nil, hops: Int = 8) throws -> [MemoryFact] {
        try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            let ids = try store.index.path(start, end, project: project?.uuidString, hops: hops)
            let path = try store.facts(ids, project: project)
            return path.count == ids.count && path.allSatisfy({ $0.active(at: Date()) }) ? path : []
        }
    }

    public func similar(to factID: String, project: UUID? = nil, limit: Int = 20) throws -> [MemoryNeighbor] {
        try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            guard try store.fact(factID, project: project)?.active(at: Date()) == true else { return [] }
            let hits = try store.index.neighbors(factID, project: project?.uuidString, limit: limit)
            return try store.matched(hits, project: project)
        }
    }
}

public struct MemoryCitation: Sendable {
    public let fact: MemoryFact
    public let conflicting: Bool
    public let evidence: [MemoryEvidence]
}

private extension MemoryCatalog {
    func evidenceRows(_ id: String, limit: Int, offset: Int) throws -> [MemoryEvidence] {
        // Two saved proposals can quote the identical passage. Keep
        // both origins in Sources and page each evidence ID just once.
        let sql = """
            SELECT body FROM (
                SELECT body,origin,id,row_number() OVER (
                    PARTITION BY json_extract(body,'$.evidence.source.kind','$.evidence.source.id',
                        '$.evidence.revision','$.evidence.location','$.evidence.quote','$.evidence.method')
                    ORDER BY json_extract(body,'$.evidence.recordedAt') DESC,origin,id
                ) AS occurrence FROM observations WHERE fact=?
            ) WHERE occurrence=1 ORDER BY origin,id LIMIT ? OFFSET ?
            """
        return try read(MemoryObservation.self, sql,
            [id, String(max(1, min(limit, 100))), String(max(offset, 0))]).map(\.evidence)
    }
}
