import Foundation

/// An authorized record and its relationships shown in Sources. A file or
/// personal entry may be removed, while other modules retain their originals.
public struct MemorySourceDetail: Sendable {
    public let summary: MemorySourceSummary
    public let facts: [MemoryFact]
    public let file: MemoryFile?
    public let entry: MemoryEntry?
}

/// Private choices belong to the local permission picker only. They are
/// deliberately absent from retrieval, history, widgets and export.
public struct MemoryPrivateChoice: Identifiable, Sendable {
    public let permission: MemoryPermission
    public let title: String
    public let date: String
    public var id: String { permission.id }
    /// Legacy run permissions and runs with missing parents can both have
    /// an absent binding. Equality alone would show a false approval.
    public var hasRequiredAssignment: Bool {
        permission.source.kind != AgentRun.kind || permission.projectBinding != nil
    }
}

extension MemoryService {
    public func sourceDetail(_ source: MemorySourceKey, project: UUID? = nil, limit: Int = 30,
                             offset: Int = 0) throws -> MemorySourceDetail {
        try requireDesktop()
        return try withIndex { store, scope, _ in
            let project = try scope.selected(project)
            var summary: MemorySourceSummary?
            let sql = "SELECT title,revision,occurrences FROM catalog WHERE origin=? AND occurrences>0"
            try store.db.memoryQuery(sql + (project == nil ? "" : " AND project=?"),
                                     [source.key] + (project.map { [$0.uuidString] } ?? [])) { row in
                summary = .init(key: source, title: memoryText(row, 0), revision: memoryText(row, 1),
                                count: Int(memoryText(row, 2)) ?? 0)
            }
            guard let header = summary, let raw = try database.memoryRow(source),
                  MemoryKey.digest(raw.data) == header.revision else {
                throw DaymarkError("This version is unavailable. Review the source and project permissions.")
            }
            let query = """
                SELECT body FROM facts
                WHERE id IN (SELECT fact FROM observations WHERE origin=?)
                """
            let arguments = [source.key] + (project.map { [$0.uuidString] } ?? []) +
                [String(max(1, min(limit, 100))), String(max(0, offset))]
            let facts = try store.read(MemoryFact.self, query + (project == nil ? "" : " AND project=?") +
                                      " ORDER BY updated DESC,id LIMIT ? OFFSET ?", arguments)
            return try .init(summary: header, facts: facts,
                             file: source.kind == MemoryFile.kind ? raw.decode(MemoryFile.self) : nil,
                             entry: source.kind == MemoryEntry.kind ? raw.decode(MemoryEntry.self) : nil)
        }
    }

    public func privateChoices(_ provider: MemoryProvider, limit: Int = 30, offset: Int = 0) throws -> [MemoryPrivateChoice] {
        try requireDesktop()
        return try database.memoryRead {
            let scope = try MemoryScope(database, access: access)
            guard provider.individual, scope.providers.contains(provider), let kind = provider.sources.first else {
                throw DaymarkError("Enable this category in Memory settings to choose individual records.")
            }
            var items = [MemoryPrivateChoice]()
            let sql = """
                SELECT json FROM records WHERE kind=?
                """ + (provider == .sessions ? " AND json_extract(json,'$.status') IN ('completed','failed','cancelled')" : "") +
                " ORDER BY seq DESC LIMIT ? OFFSET ?"
            try database.memoryQuery(sql, [kind, String(max(1, min(100, limit))), String(max(0, offset))]) { row in
                try Task.checkCancellation()
                let data = memoryData(row)
                let key: MemorySourceKey, title: String, date: String
                if provider == .diary {
                    let entry = try Database.decoder().decode(DiaryEntry.self, from: data)
                    key = .init(entry)
                    title = entry.heading
                    date = entry.dayKey
                } else {
                    let run = try Database.decoder().decode(AgentRun.self, from: data)
                    key = .init(run)
                    title = run.title
                    date = (run.finishedAt ?? run.updatedAt).formatted(date: .numeric, time: .omitted)
                }
                let permission = try database.memoryPermission(for: key)
                items.append(.init(permission: permission, title: String(title.prefix(160)), date: date))
            }
            return items
        }
    }
}

extension MemoryService {
    /// A nil project here means unassigned records, unlike a general entity
    /// lookup. A merge cannot move a record from one project into another.
    public func mergeTargets(for entity: MemoryEntity, named name: String, project: UUID?) throws -> [MemoryEntity] {
        try requireDesktop()
        return try withIndex { store, _, _ in
            guard entity.kind != .value else { return [] }
            let sql = """
                SELECT DISTINCT entity FROM names WHERE spelling=? AND project=? AND entity<>? ORDER BY entity LIMIT 64
                """
            let scope = project?.uuidString ?? ""
            let ids = try store.values(sql, [MemoryKey.normalize(name), scope, entity.id])
            var result = [MemoryEntity]()
            for id in ids {
                let rows = try store.read(MemoryFact.self,
                    "SELECT body FROM facts WHERE (subject=? OR object=?) AND project=? AND active=1 LIMIT 1",
                    [id, id, scope])
                if let row = rows.first {
                    let item = row.subject.id == id ? row.subject : row.object
                    if item.kind == entity.kind { result.append(item) }
                }
            }
            return result
        }
    }
}
