import Foundation

extension SyncReplica {
    /// This connection's own replication writes do not advance data_version.
    /// A change signals a commit by an app, CLI or other workspace writer.
    func writerVersion() throws -> Int64 {
        try locked {
            var version: Int64 = 0
            try db.run("PRAGMA data_version") { version = $0.number(0) }
            return version
        }
    }

    /// Hydrate the visible version from the record itself. For a local save or
    /// deletion the prior digest is enough to derive the next causal version.
    private func fresh(_ kind: String, _ id: UUID) throws -> [ReplicaVersion] {
        let key = [kind, id.uuidString]
        var heads = [ReplicaVersion]()
        try db.run("SELECT heads FROM sync_state WHERE kind=? AND id=?", key) { row in
            heads = try PropertyListDecoder().decode([ReplicaVersion].self, from: row.data(0))
            for version in heads { try ReplicaVersion.validate(version.clock) }
        }
        var body: Data?
        try db.run("SELECT json FROM records WHERE kind=? AND id=?", key) { row in
            body = row.data(0)
        }
        if heads.isEmpty && body == nil {
            // A create followed by deletion before any peer saw the record.
        } else if heads.first?.digest == ReplicaVersion.hash(body) {
            heads[0].body = body
        } else {
            heads = try ReplicaVersion.edited(heads, by: deviceID, body: body)
            try persist(kind, id, heads)
        }
        try db.run("DELETE FROM sync_dirty WHERE kind=? AND id=?", key)
        return heads
    }

    private func persist(_ kind: String, _ id: UUID, _ heads: [ReplicaVersion]) throws {
        var stored = heads
        stored[0].body = nil
        let conflict = heads.contains { $0.digest != heads[0].digest }
        let metadata = try replicaEncoded(stored)
        guard metadata.count + (heads[0].body?.count ?? 0) < Self.batchLimit else { throw SyncReplicaError.capacity }
        try db.run("INSERT OR REPLACE INTO sync_state(kind,id,conflict,heads) VALUES(?,?,?,?)",
                   [kind, id.uuidString, conflict ? "1" : "0"], blob: metadata)
    }

    /// All writers use replacement (fresh seq) rather than in-place JSON edits.
    /// Remove the trigger's dirty marker in this same transaction to avoid an echo.
    private func install(_ kind: String, _ id: UUID, prior: [ReplicaVersion], merged: [ReplicaVersion]) throws {
        let key = [kind, id.uuidString]
        if prior.first?.body != merged[0].body {
            if let body = merged[0].body {
                try db.run("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,CAST(? AS TEXT))", key, blob: body)
            } else {
                try db.run("DELETE FROM records WHERE kind=? AND id=?", key)
            }
            try db.run("DELETE FROM sync_dirty WHERE kind=? AND id=?", key)
        }
        try persist(kind, id, merged)
    }

    /// At most 96 dirty keys per kind per poll. A workspace with no edits only
    /// performs indexed lookups, regardless of the number of stored records.
    func batch(for peer: UUID, kinds: Set<String>) throws -> Batch? {
        var first: (String, Int64)?
        for kind in kinds.sorted() {
            var dirty = [UUID]()
            try db.run("SELECT id FROM sync_dirty WHERE kind=? ORDER BY id LIMIT 96", [kind]) { row in
                guard let id = UUID(uuidString: row.text(0)), id.uuidString == row.text(0) else { throw SyncReplicaError.invalid }
                dirty.append(id)
            }
            for id in dirty { _ = try fresh(kind, id) }
            try db.run("""
                SELECT seq FROM sync_state WHERE kind=? AND seq >
                COALESCE((SELECT upto FROM sync_sent WHERE kind=? AND peer=?),0)
                ORDER BY seq LIMIT 1
                """, [kind, kind, peer.uuidString]) { row in
                if row.number(0) < (first?.1 ?? Int64.max) { first = (kind, row.number(0)) }
            }
        }
        guard let (kind, sequence) = first else { return nil }
        var pending = [(UUID, Int64)]()
        try db.run("SELECT id,seq FROM sync_state WHERE kind=? AND seq>=? ORDER BY seq LIMIT 64",
                   [kind, String(sequence)]) { row in
            guard let id = UUID(uuidString: row.text(0)) else { throw SyncReplicaError.storage }
            pending.append((id, row.number(1)))
        }
        var items = [ReplicaItem]()
        var total = 0
        var upto = sequence
        for (id, seq) in pending {
            let item = ReplicaItem(id: id, heads: try fresh(kind, id))
            let size = try replicaEncoded(item).count
            if !items.isEmpty && total + size > Self.chunkLimit { break }
            try validate(item, kind: kind)
            items.append(item)
            total += size
            upto = seq
        }
        let bytes = try replicaEncoded(items)
        guard bytes.count <= Self.batchLimit else { throw SyncReplicaError.capacity }
        return Batch(kind: kind, upto: upto, bytes: bytes, count: items.count)
    }

    private func validate(_ item: ReplicaItem, kind: String) throws {
        guard (1...32).contains(item.heads.count) else { throw SyncReplicaError.capacity }
        for version in item.heads {
            try ReplicaVersion.validate(version.clock)
            guard ReplicaVersion.hash(version.body) == version.digest else { throw SyncReplicaError.invalid }
            if let bytes = version.body {
                guard bytes.count <= Self.batchLimit, !bytes.contains(0),
                      let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                      let key = object["id"] as? String, UUID(uuidString: key) == item.id else {
                    throw SyncReplicaError.invalid
                }
                try validateRecord(kind, item.id, bytes)
            }
        }
    }

    func merge(_ payload: Data, kind: String) throws -> Int {
        guard let items = try? PropertyListDecoder().decode([ReplicaItem].self, from: payload),
              (1...64).contains(items.count), Set(items.map(\.id)).count == items.count else {
            throw SyncReplicaError.invalid
        }
        for item in items { try validate(item, kind: kind) }
        return try db.transaction {
            try checkScope()
            var changes = 0
            for item in items {
                let current = try fresh(kind, item.id)
                let merged = try ReplicaVersion.frontier(current + item.heads)
                if merged != current {
                    try install(kind, item.id, prior: current, merged: merged)
                    changes += 1
                }
            }
            return changes
        }
    }

    public func conflicts(limit: Int = 100) throws -> [SyncConflict] {
        let limit = max(0, min(500, limit))
        return try locked {
            try db.transaction {
                try checkScope()
                var conflicts = [SyncConflict]()
                for kind in kinds.sorted() {
                    var through = Int64.max
                    while conflicts.count < limit {
                        // Refreshing a dirty row may close its conflict and replace
                        // its sequence. Page by the pre-refresh sequence so an
                        // empty page cannot conceal older unresolved versions.
                        var records = [UUID]()
                        try db.run("""
                            SELECT id,seq FROM sync_state WHERE kind=? AND conflict=1 AND seq<=?
                            ORDER BY seq DESC LIMIT \(limit)
                            """, [kind, String(through)]) { row in
                            guard let id = UUID(uuidString: row.text(0)), row.number(1) > 0 else {
                                throw SyncReplicaError.storage
                            }
                            records.append(id)
                            through = row.number(1) - 1
                        }
                        for id in records {
                            let heads = try fresh(kind, id)
                            conflicts += ReplicaVersion.conflicts(kind: kind, id: id, heads: heads)
                            if conflicts.count >= limit { return Array(conflicts.prefix(limit)) }
                        }
                        if records.count < limit { break }
                    }
                }
                return conflicts
            }
        }
    }

    /// Resolve only the reviewed pair. A concurrent edit invalidates this token.
    public func resolve(_ conflict: SyncConflict, useAlternate: Bool) throws {
        try locked {
            try db.transaction {
                try checkScope()
                let kind = conflict.kind, id = conflict.recordID
                guard kinds.contains(kind) else { throw SyncReplicaError.scope }
                let latest = try fresh(kind, id)
                guard let choice = ReplicaVersion.conflicts(kind: kind, id: id, heads: latest)
                    .first(where: { $0.id == conflict.id }) else { throw SyncReplicaError.stale }
                let selected = useAlternate ? choice.alternate : choice.current
                if let selected { try validateRecord(kind, id, selected) }
                let merged = try ReplicaVersion.edited(latest, by: deviceID, body: selected,
                                                       resolving: ReplicaVersion.hash(choice.alternate))
                try install(kind, id, prior: latest, merged: merged)
            }
        }
    }
}
