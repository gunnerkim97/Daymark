import Foundation

extension MemoryCatalog {
    // Only human-readable fields. Exclude record IDs, linked names, history,
    // model proposals and private fields absent from an active projection.
    static let extractable = """
        f.active=1 AND f.project=c.project AND (
          f.predicate IN ('records','titled','has_step','committed_to','has_owner')
          OR (f.predicate='has_status' AND c.kind='\(WorkItem.kind)')
        )
        """

    func checkExtractionAnchor(_ fact: MemoryFact) throws {
        guard fact.active(at: Date()), try self.fact(fact.id) == fact else { throw MemoryExtraction.changed }
    }

    func checkExtractionPassages(_ selected: [MemoryExtraction.Passage], for fact: MemoryFact) throws {
        guard !selected.isEmpty, selected.count <= MemoryExtraction.passageLimit,
              Set(selected.map(\.id)).count == selected.count,
              selected.reduce(0, { $0 + $1.bytes }) <= MemoryExtraction.byteLimit else {
            throw DaymarkError("Select one to six different passages containing at most 12,000 UTF-8 bytes.")
        }
        let sql = """
            SELECT o.body FROM observations o
            JOIN facts f ON f.id=o.fact JOIN catalog c ON c.origin=o.origin
            WHERE o.id=? AND o.origin=? AND c.revision=? AND f.project=? AND \(Self.extractable)
            """
        for passage in selected {
            let proof = passage.evidence
            let bindings = [passage.id, proof.source.key, proof.revision, fact.projectCode]
            guard proof.source.kind != MemoryEntry.kind,
                  let original = try read(MemoryObservation.self, sql, bindings).first,
                  original == passage.observation,
                  original.evidence.quote.utf8.elementsEqual(proof.quote.utf8),
                  passage.selectable else {
                throw MemoryExtraction.changed
            }
        }
    }
}

extension MemoryService {
    /// Other records are discoverable only within this exact project. The
    /// unassigned bucket uses the empty project code, never a wildcard.
    public func extractionSources(for fact: MemoryFact, matching query: String, offset: Int = 0) throws -> [MemorySourceSummary] {
        try requireDesktop()
        return try withIndex { store, scope, _ in
            try MemoryExtraction.checkAccess(scope)
            try store.checkExtractionAnchor(fact)
            let sql = """
                SELECT c.kind,c.record,c.title,c.revision FROM catalog c
                WHERE c.project=? AND c.occurrences>0 AND c.kind<>?
                    AND instr(lower(c.title),lower(?))>0
                    AND EXISTS (SELECT 1 FROM observations o JOIN facts f ON f.id=o.fact
                        WHERE o.origin=c.origin AND \(MemoryCatalog.extractable))
                ORDER BY c.title COLLATE NOCASE,c.origin LIMIT ? OFFSET ?
                """
            var rows = [MemorySourceSummary]()
            let bindings = [fact.projectCode, MemoryEntry.kind, String(query.prefix(240)),
                            String(MemoryExtraction.pageLength + 1), String(max(offset, 0))]
            try store.db.memoryQuery(sql, bindings) { row in
                guard let id = UUID(uuidString: memoryText(row, 1)) else { return }
                let key = MemorySourceKey(kind: memoryText(row), id: id)
                let count = try store.count("""
                    SELECT count(*) FROM observations o JOIN facts f ON f.id=o.fact
                    JOIN catalog c ON c.origin=o.origin WHERE o.origin=? AND \(MemoryCatalog.extractable)
                    """, [key.key])
                rows.append(.init(key: key, title: memoryText(row, 2), revision: memoryText(row, 3), count: count))
            }
            return rows
        }
    }

    /// Keep the original source order and line numbers. Everything in a
    /// returned page remains local until the person selects specific passages.
    public func extractionPassages(for fact: MemoryFact, source: MemorySourceKey, matching query: String = "",
                                   offset: Int = 0) throws -> MemoryExtraction.Page {
        try requireDesktop()
        guard source.kind != MemoryEntry.kind else {
            throw DaymarkError("Choose an original source, such as a note or an imported document.")
        }
        return try withIndex { store, scope, _ in
            try MemoryExtraction.checkAccess(scope)
            try store.checkExtractionAnchor(fact)
            var sql = """
                SELECT o.body FROM observations o JOIN facts f ON f.id=o.fact JOIN catalog c ON c.origin=o.origin
                WHERE o.origin=? AND f.project=? AND \(MemoryCatalog.extractable)
                """
            var bindings = [source.key, fact.projectCode]
            if !query.isEmpty {
                sql += " AND instr(lower(json_extract(o.body,'$.evidence.quote')),lower(?))>0"
                bindings.append(String(query.prefix(240)))
            }
            sql += " ORDER BY o.rowid LIMIT ? OFFSET ?"
            bindings += [String(MemoryExtraction.pageLength + 1), String(max(offset, 0))]
            let rows = try store.read(MemoryObservation.self, sql, bindings)
            return MemoryExtraction.Page(source: source, passages: rows.prefix(MemoryExtraction.pageLength).map {
                .init(observation: $0)
            }, hasMore: rows.count > MemoryExtraction.pageLength)
        }
    }

    public func previewExtraction(for fact: MemoryFact, passages: [MemoryExtraction.Passage],
                                  profile: AgentProfile) throws -> MemoryExtraction.Request {
        try requireDesktop()
        try profile.validate()
        guard [profile.name, profile.model, profile.endpoint].allSatisfy({ label in
            MemoryExtraction.safeText(label) && !label.contains(where: \.isNewline)
        }) else { throw DaymarkError("Remove hidden controls from the connection name, model or address.") }
        return try withIndex { store, scope, scan in
            try MemoryExtraction.checkAccess(scope)
            try store.checkExtractionAnchor(fact)
            try store.checkExtractionPassages(passages, for: fact)
            guard let row = try database.memoryRow(.init(profile)),
                  try row.decode(AgentProfile.self) == profile else { throw MemoryExtraction.changed }
            let saved = try row.decode(AgentProfile.self)
            let message = try MemoryExtraction.prompt(for: passages)
            let transport = try MemoryExtraction.transportDetails(saved, message: message)
            return MemoryExtraction.Request(profile: saved, message: message,
                destination: transport.destination, payload: transport.payload, arguments: transport.arguments, passages: passages,
                anchor: fact, scope: scope.fingerprint, profileRevision: MemoryKey.digest(row.data),
                profileSequence: row.sequence, databaseURL: database.url, databaseID: scan.fileID)
        }
    }

    /// Check permissions, active observations, the exact workspace and
    /// connection. Return the scan to compare under the short write lock.
    func validateExtraction(_ request: MemoryExtraction.Request) throws -> MemoryScan {
        try requireDesktop()
        return try withIndex { store, scope, scan in
            try request.checkDestination(database, scope, scan)
            try store.checkExtractionAnchor(request.anchor)
            try store.checkExtractionPassages(request.passages, for: request.anchor)
            return scan
        }
    }
}

extension MemoryExtraction.Request {
    func checkDestination(_ db: Database, _ scope: MemoryScope, _ scan: MemoryScan) throws {
        try MemoryExtraction.checkAccess(scope)
        guard db.url == databaseURL, scan.fileID == databaseID, scope.fingerprint == self.scope,
              let row = try db.memoryRow(.init(profile)), row.sequence == profileSequence,
              MemoryKey.digest(row.data) == profileRevision else { throw MemoryExtraction.changed }
    }

    func authorize(_ db: Database, scan: MemoryScan) throws {
        try db.memoryRead {
            let current = try MemoryScope(db, access: .desktop)
            try checkDestination(db, current, scan)
            let now = Date()
            guard try MemoryScan(db, current) == scan, anchor.active(at: now),
                  passages.allSatisfy({ passage in
                      let source = passage.observation
                      return (source.validFrom.map { $0 <= now } ?? true) && (source.validUntil.map { now < $0 } ?? true)
                  }) else { throw MemoryExtraction.changed }
            // The cache is useful for browsing. Each selected original must
            // independently match its recorded digest before a transfer.
            var seen = Set<MemorySourceKey>()
            for passage in passages where seen.insert(passage.evidence.source).inserted {
                guard let raw = try db.memoryRow(passage.evidence.source),
                      MemoryKey.digest(raw.data) == passage.evidence.revision else { throw MemoryExtraction.changed }
            }
        }
    }
}

extension MemoryService {
    /// Recheck retained screen contents when the workspace revision changes.
    /// Sending and saving still check again at their respective boundaries.
    public func validateExtractionSelection(for anchor: MemoryFact, passages: [MemoryExtraction.Passage]) throws {
        try requireDesktop()
        try withIndex { store, scope, _ in
            try MemoryExtraction.checkAccess(scope)
            try store.checkExtractionAnchor(anchor)
            if !passages.isEmpty { try store.checkExtractionPassages(passages, for: anchor) }
        }
    }

    public func validateExtractionPreview(_ request: MemoryExtraction.Request) throws {
        _ = try validateExtraction(request)
    }
}
