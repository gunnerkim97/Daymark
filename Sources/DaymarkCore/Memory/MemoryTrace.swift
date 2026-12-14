import Foundation

/// A path may follow a relationship in either direction. The claim, its wording,
/// review status and supporting passages always keep their original direction.
public struct MemoryPathStep: Identifiable, Equatable, Sendable {
    public let fact: MemoryFact
    public let reversed: Bool
    public let contested: Bool
    public var from: MemoryEntity { reversed ? fact.object : fact.subject }
    public var to: MemoryEntity { reversed ? fact.subject : fact.object }
    public var id: String { fact.id }
}

extension MemoryService {
    /// Look up current names and aliases by a literal prefix. Only the desktop
    /// offers browsing, since this also suggests names without a search term.
    public func nameChoices(_ typed: String, project: UUID? = nil, limit: Int = 8) throws -> [MemoryEntity] {
        guard access == .desktop else { throw DaymarkError("Choose names in the desktop app.") }
        let term = MemoryKey.normalize(String(typed.prefix(400)))
        let size = max(1, min(30, limit))
        return try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            if term.isEmpty {
                var args = [String]()
                var sql = "SELECT body FROM facts WHERE active=1"
                if let project { sql += " AND project=?"; args.append(project.uuidString) }
                sql += " ORDER BY updated DESC,id LIMIT ?"
                args.append(String(size * 2))
                var result = [MemoryEntity]()
                var seen = Set<String>()
                for row in try store.read(MemoryFact.self, sql, args) {
                    for entity in [row.subject, row.object] where entity.kind != .value && seen.insert(entity.id).inserted {
                        result.append(entity)
                        if result.count == size { return result }
                    }
                }
                return result
            }

            // BINARY collation keeps equal prefixes together, including Hangul
            // and literal % and _. Never interpret user input as a LIKE pattern.
            var args = [term]
            var sql = """
                SELECT DISTINCT n.entity FROM names AS n INDEXED BY exactName
                JOIN facts AS f ON f.id=n.fact
                WHERE n.spelling>=? AND f.active=1
                """
            if let upper = Self.afterPrefix(term) {
                sql += " AND n.spelling<?"
                args.append(upper)
            }
            if let project { sql += " AND n.project=?"; args.append(project.uuidString) }
            sql += " ORDER BY n.spelling,n.project,n.entity LIMIT ?"
            args.append(String(size))
            let ids = try store.values(sql, args)
            var result = [MemoryEntity]()
            for id in ids {
                var lookup = "SELECT body FROM facts WHERE (subject=? OR object=?) AND active=1"
                var bindings = [id, id]
                if let project { lookup += " AND project=?"; bindings.append(project.uuidString) }
                if let row = try store.read(MemoryFact.self, lookup + " LIMIT 1", bindings).first {
                    result.append(row.subject.id == id ? row.subject : row.object)
                }
            }
            return result
        }
    }

    private static func afterPrefix(_ prefix: String) -> String? {
        var remaining = prefix.unicodeScalars
        while !remaining.isEmpty {
            let last = remaining.removeLast()
            if last.value == 0x10ffff { continue }
            let next = last.value == 0xd7ff ? 0xe000 : last.value + 1
            guard let scalar = Unicode.Scalar(next) else { return nil }
            remaining.append(scalar)
            return String(remaining)
        }
        return nil
    }

    /// All names, original claims and conflict flags come from one authorized
    /// index generation. Never reuse the text of an older endpoint selection.
    public func trace(from start: String, to end: String, project: UUID? = nil, hops: Int = 8) throws -> [MemoryPathStep] {
        guard start != end else { throw DaymarkError("Choose two different names.") }
        guard (1...16).contains(hops) else { throw DaymarkError("Choose between 1 and 16 steps.") }
        return try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            let ids = try store.index.path(start, end, project: project?.uuidString, hops: hops)
            guard !ids.isEmpty else { return [] }
            let route = try store.facts(ids, project: project)
            var steps = [MemoryPathStep]()
            var current = start
            let now = Date()
            for fact in route {
                guard fact.active(at: now), current == fact.subject.id || current == fact.object.id else { return [] }
                let step = MemoryPathStep(fact: fact, reversed: fact.subject.id != current,
                                          contested: try store.conflicts(fact))
                steps.append(step)
                current = step.to.id
            }
            guard steps.count == ids.count, current == end else { return [] }
            return steps
        }
    }
}
