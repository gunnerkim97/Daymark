import Foundation

/// An aggregate for each project and a separate unfiled bucket. Keeping
/// source totals in the same transaction as the catalog avoids scanning
/// every approved source each time a short briefing is built.
extension MemoryCatalog {
    static let totalsVersion = 1

    func sourceTotals(project: UUID?) throws -> (sources: Int, bytes: Int) {
        let condition = project == nil ? "" : " WHERE project=?"
        var result = (0, 0)
        let sql = "SELECT coalesce(sum(sources),0),coalesce(sum(bytes),0) FROM sourceTotals" + condition
        try db.memoryQuery(sql, project.map { [$0.uuidString] } ?? []) { row in
            result = (Int(memoryText(row, 0)) ?? 0, Int(memoryText(row, 1)) ?? 0)
        }
        return result
    }

    func recountSources() throws {
        try db.memorySchema("""
            DELETE FROM sourceTotals;
            INSERT INTO sourceTotals(project,sources,bytes)
                SELECT project,count(*),sum(sourceBytes) FROM catalog WHERE occurrences>0 GROUP BY project;
            """)
    }

    func subtractSource(_ origin: String) throws {
        // This runs before the old row is replaced. A move across projects,
        // including unfiling a note, must remove exactly the old contribution.
        try db.memoryQuery("""
            UPDATE sourceTotals
            SET sources=sources-1,bytes=bytes-(SELECT sourceBytes FROM catalog WHERE origin=?1)
            WHERE project=(SELECT project FROM catalog WHERE origin=?1 AND occurrences>0)
            """, [origin])
    }

    func addSource(project: String, bytes: Int) throws {
        try db.memoryQuery("""
            INSERT INTO sourceTotals(project,sources,bytes) VALUES (?,1,?)
            ON CONFLICT(project) DO UPDATE SET sources=sources+1,bytes=bytes+excluded.bytes
            """, [project, String(bytes)])
    }
}
