import Foundation

/// Storage maintenance belongs to the local user. A copy can outlive the
/// permission to project it. This metadata contains no titles or passages.
public enum MemoryCopyKind: String, CaseIterable, Identifiable, Sendable {
    case entry = "Personal entry"
    case correction = "Correction"
    case suggestion = "Model suggestion"
    case handoff = "Agent proposal"
    case document = "Imported file"
    public var id: String { rawValue }
}

public struct MemorySavedCopy: Identifiable, Equatable, Sendable {
    public let key: MemorySourceKey
    public let kind: MemoryCopyKind
    public let origin: MemorySourceKey?
    public let date: Date
    public let bytes: Int
    public var id: String { key.key }
    fileprivate let revision: String
    fileprivate let sequence: Int64

    fileprivate init(_ row: MemorySourceRow) throws {
        key = row.key
        revision = MemoryKey.digest(row.data)
        sequence = row.sequence
        bytes = row.data.count
        if row.key.kind == MemoryFile.kind {
            let file = try row.decode(MemoryFile.self)
            kind = .document
            origin = nil
            date = file.updated
        } else {
            let entry = try row.decode(MemoryEntry.self)
            if entry.copiedSubject != nil { kind = .correction }
            else if entry.method == .model { kind = .suggestion }
            else if entry.method == .worker { kind = .handoff }
            else { kind = .entry }
            origin = entry.copiedSubject?.origin ?? entry.citation?.source
            date = entry.createdAt
        }
    }
}

extension MemoryService {
    /// Do not call withIndex here. In particular, cleanup must be available
    /// without enabling Memory or loading a single embedding.
    public func savedCopies(kind: MemoryCopyKind? = nil, relatedTo source: MemorySourceKey? = nil,
                            limit: Int = 20, offset: Int = 0) throws -> [MemorySavedCopy] {
        try requireDesktop()
        var sql = "SELECT kind,id,seq,json FROM records WHERE kind IN (?,?)"
        var values = [MemoryEntry.kind, MemoryFile.kind]
        if let kind {
            sql += " AND kind=?"
            values.append(kind == .document ? MemoryFile.kind : MemoryEntry.kind)
            switch kind {
            case .document: break
            case .correction: sql += " AND json_extract(json,'$.copiedSubject') IS NOT NULL"
            case .entry, .suggestion, .handoff:
                sql += " AND json_extract(json,'$.copiedSubject') IS NULL AND json_extract(json,'$.method')=?"
                values.append(kind == .entry ? "person" : (kind == .suggestion ? "model" : "worker"))
            }
        }
        if let source {
            sql += """
                 AND ((kind=? AND id=?) OR
                 (json_extract(json,'$.copiedSubject.origin.kind')=? AND json_extract(json,'$.copiedSubject.origin.id')=?) OR
                 (json_extract(json,'$.citation.source.kind')=? AND json_extract(json,'$.citation.source.id')=?))
                """
            for _ in 0..<3 { values += [source.kind, source.id.uuidString] }
        }
        sql += " ORDER BY seq DESC LIMIT ? OFFSET ?"
        values += [String(max(1, min(limit, 50))), String(max(0, offset))]
        var result = [MemorySavedCopy]()
        try database.memoryQuery(sql, values) { row in
            try Task.checkCancellation()
            let type = memoryText(row)
            guard let id = UUID(uuidString: memoryText(row, 1)),
                  let sequence = Int64(memoryText(row, 2)) else { throw DaymarkError("A saved copy has an invalid identifier.") }
            let raw = MemorySourceRow(key: .init(kind: type, id: id), sequence: sequence, data: memoryData(row, 3))
            result.append(try MemorySavedCopy(raw))
        }
        return result
    }

    /// Compare both revision and sequence, even if the visible type, size
    /// and display date match. Never follow the citation to delete its parent.
    public func deleteSavedCopy(_ copy: MemorySavedCopy) throws {
        try requireDesktop()
        try database.transaction {
            guard let row = try database.memoryRow(copy.key),
                  row.sequence == copy.sequence, MemoryKey.digest(row.data) == copy.revision else {
                throw DaymarkError("This copy changed or was removed. Review the latest list before deleting.")
            }
            switch copy.key.kind {
            case MemoryFile.kind:
                try MemoryCollectionLink.detach(copy.key.id, in: database)
                try database.delete(MemoryFile.self, id: copy.key.id)
            case MemoryEntry.kind: try database.delete(MemoryEntry.self, id: copy.key.id)
            default: throw DaymarkError("Only Memory entries and imported copies can be deleted here.")
            }
        }
        // Workspace.reload schedules background cleanup. Every authorized
        // reader also verifies the workspace generation before a query.
    }
}
