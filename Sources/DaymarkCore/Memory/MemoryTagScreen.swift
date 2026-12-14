import Foundation

extension MemoryScreen {
    /// Before tag screen v1 the optional hash was recognized for English
    /// exclusions only. Send newly private records through the normal delta
    /// so their dependents, vectors and citations are rechecked together.
    static func addChangedTags(in database: Database, scope: MemoryScope,
                               to sources: inout Set<MemorySourceKey>) throws {
        for kind in [WorkItem.kind, Note.kind, OutcomeGoal.kind] where scope.sourceKinds.contains(kind) {
            let sql = kind == OutcomeGoal.kind ? """
                SELECT r.id, json_extract(t.value, '$.tag')
                FROM records r CROSS JOIN json_each(r.json, '$.targets') t
                WHERE r.kind=? AND t.type='object' AND json_type(t.value, '$.tag')='text'
                """ : """
                SELECT r.id, t.value
                FROM records r CROSS JOIN json_each(r.json, '$.tags') t
                WHERE r.kind=? AND t.type='text'
                """
            try database.memoryQuery(sql, [kind]) { row in
                try Task.checkCancellation()
                let tag = MemoryKey.normalize(memoryText(row, 1))
                guard tag.hasPrefix("#"), tag != "#private", tag != "#no-memory", isPrivateTag(tag) else { return }
                guard let id = UUID(uuidString: memoryText(row)) else { throw MemoryRetry.changed }
                sources.insert(MemorySourceKey(kind: kind, id: id))
            }
        }
    }
}
