import Foundation

/// A receipt records a prepared selection. It cannot prove delivery, that
/// the consumer read a line or that any particular decision relied on it.
public struct MemoryImpact: Identifiable, Sendable {
    public struct Change: Identifiable, Sendable {
        public let id: Int
        public let status: MemoryReceiptCheck.Status
        public let disputed: Bool
    }

    public let id: UUID
    public let date: Date
    public let positions: [Int]
    public let selected: Int
    public let changes: [Change]
    public let reviewed: Bool
    public var unavailable: Int { changes.filter { $0.status == .unavailable }.count }
    public var needsReview: Bool { !reviewed && !changes.isEmpty }
    public var conflicts: Int { changes.filter(\.disputed).count }

    fileprivate let project: UUID?
    fileprivate let digest: String
    fileprivate let reviewToken: String?
}

public struct MemoryImpactPage: Sendable {
    public let items: [MemoryImpact]
    public let next: UUID?
    public let transition: Date?
    public var pending: Int { items.filter(\.needsReview).count }
}

extension MemoryCatalog {
    /// Always derive change flags from current authorized records. Persist
    /// only an acknowledgement of the exact change set, never old passages.
    fileprivate func impact(_ id: UUID, project: UUID?, factID: String?, scope: MemoryScope,
                            desktop: Bool) throws -> (MemoryImpact, MemoryReceiptCheck) {
        let assessment = try inspectReceipt(id, project: project, scope: scope, budget: .compact)
        let receipt = assessment.remaining.receipt
        guard receipt.session else { throw DaymarkError("Select a session briefing.") }
        var matched = [Int]()
        if let factID {
            for (i, selection) in receipt.selections.enumerated() where selection.id == factID {
                matched.append(i + 1)
            }
            guard !matched.isEmpty else { throw MemoryRetry.changed }
        }

        var changes = [MemoryImpact.Change]()
        var stamps = [id.uuidString]
        for item in assessment.items where item.status != .current {
            changes.append(MemoryImpact.Change(id: item.id, status: item.status, disputed: item.conflicting))
            if desktop {
                stamps.append(String(item.id))
                stamps.append(item.status.rawValue)
                stamps.append(item.conflicting ? "disputed" : "clear")
                if let fact = item.fact {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys]
                    stamps.append(MemoryKey.digest(try encoder.encode(fact)))
                }
            }
        }
        let digest = desktop ? MemoryKey.fingerprint(stamps.joined(separator: "/")) : ""
        var token: String?
        var reviewed = false
        if desktop {
            try db.memoryQuery("SELECT token,digest FROM impactReviews WHERE receipt=?", [id.uuidString]) { row in
                token = memoryText(row)
                reviewed = !changes.isEmpty && digest == memoryText(row, 1)
            }
        }
        let item = MemoryImpact(id: id, date: receipt.date, positions: matched, selected: receipt.selections.count,
                            changes: changes, reviewed: reviewed, project: receipt.project, digest: digest,
                            reviewToken: token)
        return (item, assessment)
    }

    fileprivate func priorSessions(project: UUID?, factID: String?, after: UUID?, limit: Int) throws -> [UUID] {
        var sql = "SELECT r.id FROM receipts r"
        var params = [String]()
        if let factID {
            sql += " JOIN retrieved t ON t.receipt=r.id AND t.fact=?"
            params.append(factID)
        }
        sql += " WHERE json_extract(r.body,'$.session')=1"
        if let project {
            sql += " AND r.project=?"
            params.append(project.uuidString)
        }
        if let after {
            // A guessed receipt from a different scope cannot serve as a
            // timestamp oracle. Verify membership in this exact selection.
            let check = sql + " AND r.id=?"
            guard try values(check, params + [after.uuidString]).first == after.uuidString else {
                throw DaymarkError("The previous session page is unavailable. Start from the newest briefings.")
            }
            sql += " AND (r.time,r.id)<(SELECT time,id FROM receipts WHERE id=?)"
            params.append(after.uuidString)
        }
        sql += " ORDER BY r.time DESC,r.id DESC LIMIT ?"
        params.append(String(limit))
        return try values(sql, params).map {
            guard let id = UUID(uuidString: $0) else { throw MemoryRetry.changed }
            return id
        }
    }
}

extension MemoryService {
    /// Search the index in the reverse direction, by the exact relationship
    /// originally selected. Changing evidence does not erase that selection.
    public func affectedSessions(factID: String? = nil, project: UUID? = nil, after: UUID? = nil,
                                 limit: Int = 12) throws -> MemoryImpactPage {
        guard (1...32).contains(limit) else { throw DaymarkError("Choose 1 to 32 sessions per page.") }
        return try withIndex { store, scope, _ in
            let selected = try scope.selected(project)
            if let factID {
                guard factID.utf8.count <= 256, !factID.contains("\0"),
                      try store.fact(factID, project: selected) != nil else {
                    throw DaymarkError("The selected relationship is unavailable.")
                }
            }
            let transition = try store.state()?.nextChange
            let ids = try store.priorSessions(project: selected, factID: factID, after: after, limit: limit + 1)
            var items = [MemoryImpact]()
            for id in ids.prefix(limit) {
                try Task.checkCancellation()
                items.append(try store.impact(id, project: selected, factID: factID, scope: scope, desktop: access == .desktop).0)
            }
            guard transition.map({ $0 > Date() }) ?? true else { throw MemoryRetry.changed }
            return MemoryImpactPage(items: items, next: ids.count > limit ? items.last?.id : nil, transition: transition)
        }
    }

    private func checkedImpact(_ item: MemoryImpact, store: MemoryCatalog,
                               scope: MemoryScope) throws -> MemoryReceiptCheck {
        let (current, lines) = try store.impact(item.id, project: item.project, factID: nil,
                                                scope: scope, desktop: true)
        guard !item.digest.isEmpty, current.digest == item.digest, current.reviewToken == item.reviewToken,
              current.reviewed == item.reviewed, current.project == item.project,
              try store.state()?.nextChange.map({ $0 > Date() }) ?? true else {
            throw DaymarkError("The briefing changed. Check the current lines before reviewing it.")
        }
        return lines
    }

    /// Fetch the detail and revalidate the summary in the same read. An
    /// old window cannot silently display or sign off on a newer correction.
    public func impactDetail(_ item: MemoryImpact) throws -> MemoryReceiptCheck {
        try requireDesktop()
        return try withIndex { store, scope, _ in
            try checkedImpact(item, store: store, scope: scope)
        }
    }

    /// The screen opens every change on a receipt before offering review.
    /// A mark covers the whole receipt, never a filtered subset of lines.
    public func reviewImpact(_ item: MemoryImpact, reviewed: Bool) throws {
        try requireDesktop()
        guard !item.changes.isEmpty, !item.digest.isEmpty, item.reviewed != reviewed else {
            throw DaymarkError("Only changed session briefings can be reviewed.")
        }
        try withIndex(write: true) { store, scope, _ in
            _ = try checkedImpact(item, store: store, scope: scope)
            // Preserve a version even on undo to prevent an open, older
            // panel from replaying its first mark.
            try Task.checkCancellation()
            try store.db.memoryQuery("INSERT OR REPLACE INTO impactReviews VALUES (?,?,?)",
                                     [item.id.uuidString, UUID().uuidString, reviewed ? item.digest : ""])
        }
    }
}
