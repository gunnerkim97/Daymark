import Foundation
import SQLite3

/// A disposable materialized view under a private directory beside the
/// workspace. Only the main database is authoritative and part of a backup.
struct MemoryCatalog: Sendable {
    let root: URL
    let db: Database
    let index: RustIndex

    // This version describes term analysis only. The on-disk frame and
    // the vector space are unchanged. Repacking rows updates old postings.
    static let lexicalVersion = 2
    static let tagScreenVersion = 1
    struct State: Codable {
        let scan: MemoryScan
        let generation: UInt64
        let nextChange: Date?
        let synced: Date
        let affected: Int
        let indexed: Int
        var terms: Int? = MemoryCatalog.lexicalVersion
        var totals: Int? = MemoryCatalog.totalsVersion
        // Absent keys decode to nil. Only a checked, saved generation
        // receives the current screen version.
        var tagScreen: Int? = MemoryCatalog.tagScreenVersion
    }

    static func directory(_ workspace: Database) -> URL {
        workspace.url.resolvingSymlinksInPath().appendingPathExtension("memory")
    }

    init(_ workspace: Database) throws {
        let directory = Self.directory(workspace)
        let files = FileManager.default
        if files.fileExists(atPath: directory.path) {
            let attributes = try files.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw DaymarkError("The memory folder must be a local directory.")
            }
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } else {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        root = directory
        index = RustIndex(directory: directory.appendingPathComponent("index", isDirectory: true))
        db = try Database(url: directory.appendingPathComponent("catalog.sqlite"), busyTimeoutMilliseconds: 12_000)
        try db.memorySchema("""
            PRAGMA secure_delete=ON;
            PRAGMA cache_size=-32768;
            PRAGMA mmap_size=134217728;
            PRAGMA temp_store=MEMORY;
            CREATE TABLE IF NOT EXISTS checkpoint (id INTEGER PRIMARY KEY, body TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS catalog (
                origin TEXT PRIMARY KEY, kind TEXT NOT NULL, record TEXT NOT NULL,
                revision TEXT NOT NULL, title TEXT NOT NULL, occurrences INTEGER NOT NULL, project TEXT NOT NULL, sourceBytes INTEGER NOT NULL
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS sourceTotals (
                project TEXT PRIMARY KEY, sources INTEGER NOT NULL CHECK(sources>=0), bytes INTEGER NOT NULL CHECK(bytes>=0)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS catalogSources ON catalog(kind,record);
            CREATE TABLE IF NOT EXISTS dependencies (origin TEXT, target TEXT, PRIMARY KEY(origin,target)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS aliasInputs (
                origin TEXT, entity TEXT, project TEXT, source TEXT, kind TEXT, name TEXT,
                PRIMARY KEY(origin, entity)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS mergeInputs ON aliasInputs(entity, project, kind, origin);
            CREATE INDEX IF NOT EXISTS splitInputs ON aliasInputs(source, project, entity);
            CREATE TABLE IF NOT EXISTS observations (
                id TEXT PRIMARY KEY, origin TEXT NOT NULL, fact TEXT NOT NULL, body TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS perSource ON observations(origin, fact);
            CREATE INDEX IF NOT EXISTS support ON observations(fact, origin);
            CREATE TABLE IF NOT EXISTS facts (
                id TEXT PRIMARY KEY, project TEXT NOT NULL, subject TEXT NOT NULL, predicate TEXT NOT NULL,
                object TEXT NOT NULL, negated INTEGER NOT NULL, exclusive INTEGER NOT NULL,
                category TEXT NOT NULL, trust TEXT NOT NULL, updated REAL NOT NULL, active INTEGER NOT NULL,
                changeAt REAL, pending INTEGER NOT NULL, supportSize INTEGER NOT NULL, body TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS names (
                fact TEXT, entity TEXT, spelling TEXT, project TEXT, PRIMARY KEY(fact, entity, spelling)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS embeddings (key TEXT PRIMARY KEY, floats TEXT NOT NULL) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS representations (fact TEXT, slot INTEGER, key TEXT, PRIMARY KEY(fact, slot)) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS inUse ON representations(key);
            CREATE TABLE IF NOT EXISTS receipts (
                id TEXT PRIMARY KEY, project TEXT, run TEXT, time REAL, body TEXT NOT NULL
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS recent ON receipts(time DESC);
            CREATE TABLE IF NOT EXISTS retrieved (receipt TEXT, fact TEXT, PRIMARY KEY(receipt,fact)) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS popularity ON retrieved(fact);
            CREATE TABLE IF NOT EXISTS impactReviews (
                receipt TEXT PRIMARY KEY, token TEXT NOT NULL, digest TEXT NOT NULL
            ) WITHOUT ROWID;
        \(Self.lookupIndexes)
        """)
    }

    // Build lookup indexes in one ordered pass for a large, empty
    // catalog. Keep constraints and indexes needed by projection online.
    // Both schema changes are inside the same IMMEDIATE transaction as
    // projection. Cancellation or a crash rolls the whole transaction back.
    private static let lookupIndexes = """
            CREATE INDEX IF NOT EXISTS endpoints ON facts(subject, project, predicate, active, object, negated, exclusive, updated, id);
            CREATE INDEX IF NOT EXISTS summary ON facts(active,project,trust,pending,changeAt,supportSize);
            CREATE INDEX IF NOT EXISTS reversed ON facts(object, project, active);
            CREATE INDEX IF NOT EXISTS history ON facts(updated DESC, id);
            CREATE INDEX IF NOT EXISTS inProject ON facts(project, updated DESC, id);
            CREATE INDEX IF NOT EXISTS transitions ON facts(changeAt) WHERE changeAt IS NOT NULL;
            CREATE INDEX IF NOT EXISTS waiting ON facts(pending, updated DESC) WHERE pending = 1;
            CREATE INDEX IF NOT EXISTS exactName ON names(spelling,project,entity);
            CREATE INDEX IF NOT EXISTS backLinks ON dependencies(target,origin);
            """

    func deferLookupIndexes() throws {
        try db.memorySchema("""
            DROP INDEX endpoints;
            DROP INDEX summary;
            DROP INDEX reversed;
            DROP INDEX history;
            DROP INDEX inProject;
            DROP INDEX transitions;
            DROP INDEX waiting;
            DROP INDEX exactName;
            DROP INDEX backLinks;
            """)
    }

    func restoreLookupIndexes() throws {
        try db.memorySchema(Self.lookupIndexes)
    }

    func read<T: Decodable>(_ type: T.Type, _ sql: String, _ params: [String] = []) throws -> [T] {
        let decoder = JSONDecoder()
        var result = [T]()
        try db.memoryQuery(sql, params) { result.append(try decoder.decode(type, from: memoryData($0))) }
        return result
    }
    func values(_ sql: String, _ params: [String] = []) throws -> [String] {
        var found = [String]()
        try db.memoryQuery(sql, params) { found.append(memoryText($0)) }
        return found
    }
    func count(_ sql: String, _ params: [String] = []) throws -> Int {
        var result = 0
        try db.memoryQuery(sql, params) { result = Int(sqlite3_column_int64($0, 0)) }
        return result
    }
    func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    func state() throws -> State? { try read(State.self, "SELECT body FROM checkpoint WHERE id=1").first }
    func save(_ state: State) throws {
        try db.memoryQuery("INSERT OR REPLACE INTO checkpoint VALUES (1,?)", [json(state)])
    }

    func fact(_ id: String, project: UUID? = nil) throws -> MemoryFact? {
        let sql = "SELECT body FROM facts WHERE id=?" + (project != nil ? " AND project=?" : "")
        return try read(MemoryFact.self, sql, [id] + (project.map { [$0.uuidString] } ?? [])).first
    }

    func facts(_ ids: [String], project: UUID? = nil) throws -> [MemoryFact] {
        guard !ids.isEmpty else { return [] }
        let keys = ids.map { _ in "?" }.joined(separator: ",")
        let sql = "SELECT body FROM facts WHERE id IN (\(keys))" + (project != nil ? " AND project=?" : "")
        let values = try read(MemoryFact.self, sql, ids + (project.map { [$0.uuidString] } ?? []))
        let map = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
        return ids.compactMap { map[$0] }
    }

    func wipe() throws {
        try index.reset()
        try db.memorySchema("""
            DELETE FROM checkpoint;
            DELETE FROM catalog;
            DELETE FROM sourceTotals;
            DELETE FROM dependencies;
            DELETE FROM aliasInputs;
            DELETE FROM observations;
            DELETE FROM facts;
            DELETE FROM names;
            DELETE FROM embeddings;
            DELETE FROM representations;
            DELETE FROM receipts;
            DELETE FROM retrieved;
            DELETE FROM impactReviews;
            """)
    }
    func flushDeleted() throws {
        // Fire only after commit. A concurrent reader may defer truncation.
        try db.memorySchema("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func aliasSources(for entities: Set<String>) throws -> Set<MemorySourceKey> {
        var result = Set<MemorySourceKey>()
        let sql = "SELECT kind,record FROM catalog WHERE origin IN (SELECT origin FROM aliasInputs WHERE entity=?)"
        for entity in entities {
            try db.memoryQuery(sql, [entity]) { row in
                guard let id = UUID(uuidString: memoryText(row, 1)) else { throw MemoryRetry.changed }
                result.insert(MemorySourceKey(kind: memoryText(row), id: id))
            }
        }
        return result
    }

    /// Recompute exactly the occurrences touched by a source. Dependencies
    /// point directly at every underlying record read by an adapter.
    func replace(_ key: MemorySourceKey, in workspace: Database, scope: MemoryScope,
                 rules: MemoryRules, owners: MemoryNoteOwners, initial: Bool,
                 trackTotals: Bool, affected: inout Set<String>) throws {
        if trackTotals { try subtractSource(key.key) }
        if !initial {
            affected.formUnion(try values("SELECT fact FROM observations WHERE origin=?", [key.key]))
            try db.memoryQuery("DELETE FROM observations WHERE origin=?", [key.key])
            try db.memoryQuery("DELETE FROM dependencies WHERE origin=?", [key.key])
            if !rules.involved.isEmpty {
                try db.memoryQuery("DELETE FROM aliasInputs WHERE origin=?", [key.key])
            }
        }
        guard let raw = try workspace.memoryRow(key) else {
            try db.memoryQuery("DELETE FROM catalog WHERE origin=?", [key.key])
            return
        }
        var reader = MemorySourceReader(workspace: workspace, scope: scope, owners: owners)
        let projection = try reader.project(raw)
        let observations = projection?.observations ?? []
        for source in reader.dependencies {
            try db.memoryQuery("INSERT OR IGNORE INTO dependencies VALUES (?,?)", [key.key, source])
        }
        var recorded = Set<String>()
        var locations = Set<String>()
        var sourceBytes = 0
        var occurrences = 0
        for item in observations {
            if rules.forgotSource(item, origin: key) { continue }
            if !rules.involved.isEmpty {
                for endpoint in [item.subject, item.object]
                    where rules.involved.contains(endpoint.id) && recorded.insert(endpoint.id).inserted {
                    try db.memoryQuery("INSERT INTO aliasInputs VALUES (?,?,?,?,?,?)", [
                        key.key, endpoint.id, item.project?.uuidString ?? "", item.evidence.source.key,
                        endpoint.kind.rawValue, endpoint.name
                    ])
                }
            }
            let row = rules.adjusted(item)
            let id = row.factID
            // Older forget decisions can lack original source pairs.
            guard rules.resolutions[id]?.choice != .forget else { continue }
            occurrences += 1
            if locations.insert(item.evidence.location).inserted {
                sourceBytes += item.evidence.quote.utf8.count + 1
            }
            try db.memoryQuery("INSERT OR REPLACE INTO observations VALUES (?,?,?,?)",
                               [row.id, key.key, id, json(row)])
            affected.insert(id)
        }
        // A key still participates in change tracking after the last
        // eligible claim disappears. Its catalog row needs no source text.
        let visible = occurrences > 0 ? projection : nil
        let project = visible?.project?.uuidString ?? ""
        if let visible {
            sourceBytes += visible.title.utf8.count + 1
            if trackTotals { try addSource(project: project, bytes: sourceBytes) }
        }
        try db.memoryQuery("INSERT OR REPLACE INTO catalog VALUES (?,?,?,?,?,?,?,?)",
                           [key.key, key.kind, key.id.uuidString, visible?.revision ?? "",
                            visible?.title ?? "", String(occurrences), project, String(sourceBytes)])
    }

    /// Only current claims have a path in the live graph. The historical
    /// ledger is available explicitly by ID and through the timeline.
    func update(_ id: String, rules: MemoryRules, at now: Date,
                settings: MemoryEmbeddingSettings, initial: Bool) throws -> RustFact? {
        let items = try read(MemoryObservation.self, "SELECT body FROM observations WHERE fact=?", [id])
        if !initial {
            try db.memoryQuery("DELETE FROM names WHERE fact=?", [id])
            try db.memoryQuery("DELETE FROM representations WHERE fact=?", [id])
        }
        guard let fact = rules.combine(items) else {
            try db.memoryQuery("DELETE FROM facts WHERE id=?", [id])
            return nil
        }
        let live = fact.active(at: now)
        let deadline = [fact.validFrom, fact.validUntil].compactMap { $0 }.filter { $0 > now }.min()
        let pending = live && settings.enabled
        let support = items.count == 1 ? 1 : Set(items.map { $0.evidence.id }).count
        let bindings = [
            fact.id, fact.projectCode, fact.subject.id, fact.predicate.rawValue, fact.object.id, fact.negated ? "1" : "0",
            fact.predicate.unique ? "1" : "0", fact.category.rawValue, fact.trust.rawValue,
            String(fact.updated.timeIntervalSince1970), live ? "1" : "0",
            deadline.map { String($0.timeIntervalSince1970) } ?? "", pending ? "1" : "0", String(support), try json(fact)
        ]
        try db.memoryQuery("INSERT OR REPLACE INTO facts VALUES (?,?,?,?,?,?,?,?,?,?,?,NULLIF(?,''),?,?,?)", bindings)
        guard live else { return nil }
        for entity in [fact.subject, fact.object] where entity.kind != .value {
            for alias in [entity.name] + entity.aliases {
                try db.memoryQuery("INSERT OR IGNORE INTO names VALUES (?,?,?,?)",
                                   [id, entity.id, MemoryKey.normalize(alias), fact.projectCode])
            }
        }
        return fact.edge()
    }
}
