import Foundation

private struct BriefSwitches: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// The single grant is bound to one reviewed snapshot. Saving another
/// preference, even re-enabling a module, invalidates the grant.
public struct BriefAccess: Record {
    public static let kind = "briefCountAccess"
    public static let key = UUID(uuidString: "A134F481-0C10-42DF-B503-475AA7D02A6B")!
    public let id: UUID
    public let revision: UUID
    public let brief: UUID
    let briefRevision: UUID
    let preferences: Int64?
    let policy: Int64?
    let workspace: UInt64
    public let starts: Date
    public let ends: Date
}

public struct BriefReviewService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    private func policy() throws -> BriefPolicy {
        let disabled = try database.all(BriefSwitches.self, limit: 1).first?.disabled ?? []
        let policy = BriefPolicy(disabled: disabled, exclusions: try MemoryPolicy.current(database).exclusions)
        guard policy.enabled else { throw DaymarkError("Turn on Check the brief in Settings.") }
        return policy
    }

    private func resolve(_ brief: BriefReview, policy: BriefPolicy) throws -> BriefReading {
        var book: Manuscript?
        if policy.canLink, let source = brief.draft.source {
            book = try database.get(Manuscript.self, id: source.manuscript)
        }
        guard let reading = policy.resolve(brief, manuscript: book) else { throw briefReviewChanged }
        return reading
    }

    private func current(_ snapshot: BriefReview) throws -> BriefReview {
        guard let saved = try database.get(BriefReview.self, id: snapshot.id),
              saved.revision == snapshot.revision, saved == snapshot else { throw briefReviewChanged }
        return saved
    }

    public func read(_ id: UUID) throws -> BriefReading {
        try database.memoryRead {
            let permissions = try policy()
            guard let item = try database.get(BriefReview.self, id: id) else { throw briefReviewChanged }
            return try resolve(item, policy: permissions)
        }
    }

    @discardableResult
    public func create(_ brief: BriefReview) throws -> BriefReading {
        try brief.validate()
        guard brief.draftNumber == 1, brief.requirements.allSatisfy({ $0.passage == nil && $0.check == nil }) else {
            throw briefReviewChanged
        }
        return try database.transaction {
            guard try database.get(BriefReview.self, id: brief.id) == nil else { throw briefReviewChanged }
            let reading = try resolve(brief, policy: policy())
            guard reading.text != nil else { throw briefReviewChanged }
            try database.save(brief)
            return reading
        }
    }

    @discardableResult
    public func revise(_ reading: BriefReading, _ change: BriefRevision, now: Date = Date()) throws -> BriefReading {
        // Prepare longer string comparisons before taking the writer lock.
        let next = try reading.applying(change, now: now)
        let changedDraft: Bool
        if case .draft = change { changedDraft = true } else { changedDraft = false }
        return try database.transaction { try commit(reading, next: next, changedDraft: changedDraft) }
    }

    private func commit(_ reading: BriefReading, next: BriefReview, changedDraft: Bool) throws -> BriefReading {
        let access = try policy()
        let saved = try current(reading.review)
        let latest = try resolve(saved, policy: access)
        guard latest == reading else { throw briefReviewChanged }
        let result = try resolve(next, policy: access)
        if changedDraft, result.text == nil { throw briefReviewChanged }
        try revokeIfNeeded(id: saved.id)
        try database.save(next)
        return result
    }

    @discardableResult
    public func checkpoint(_ brief: BriefReview, name: String, now: Date = Date()) throws -> BriefVersion {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try BriefText.line(title, max: 100, label: "version name")
        return try database.transaction {
            _ = try policy()
            let saved = try current(brief)
            guard let text = saved.draft.localText else {
                throw DaymarkError("Save linked versions directly in Writing room.")
            }
            let version = BriefVersion(id: UUID(), brief: saved.id, number: saved.draftNumber,
                                       title: title, text: text, savedAt: BriefText.second(now))
            try database.save(version)
            return version
        }
    }

    /// Optional retention and replacement commit as a single operation.
    /// Saving a stale version or a failed revision cannot leave a copy.
    @discardableResult
    public func replace(_ reading: BriefReading, with draft: BriefDraft,
                        keepAs name: String?, now: Date = Date()) throws -> BriefReading {
        let change = BriefRevision.draft(draft)
        guard let name else { return try revise(reading, change, now: now) }
        let next = try reading.applying(change, now: now)
        return try database.transaction {
            try checkpoint(reading.review, name: name, now: now)
            return try commit(reading, next: next, changedDraft: true)
        }
    }

    @discardableResult
    public func restore(_ version: BriefVersion, to reading: BriefReading, now: Date = Date()) throws -> BriefReading {
        let next = try reading.applying(.draft(.written(version.text)), now: now)
        return try database.transaction {
            guard version.brief == reading.id,
                  try database.get(BriefVersion.self, id: version.id) == version else { throw briefReviewChanged }
            return try commit(reading, next: next, changedDraft: true)
        }
    }

    public func delete(_ version: BriefVersion) throws {
        try database.transaction {
            _ = try policy()
            guard try database.get(BriefVersion.self, id: version.id) == version else { throw briefReviewChanged }
            try database.delete(BriefVersion.self, id: version.id)
        }
    }

    public func delete(_ brief: BriefReview, versions: [BriefVersion]) throws {
        try database.transaction {
            _ = try policy()
            let saved = try current(brief)
            let present = try database.all(BriefVersion.self).filter { $0.brief == saved.id }
            guard present.count == versions.count, Set(present.map(\.id)) == Set(versions.map(\.id)) else {
                throw briefReviewChanged
            }
            for version in present { try database.delete(BriefVersion.self, id: version.id) }
            try revokeIfNeeded(id: saved.id)
            try database.delete(BriefReview.self, id: saved.id)
        }
    }

    private func revokeIfNeeded(id: UUID) throws {
        if try database.get(BriefAccess.self, id: BriefAccess.key)?.brief == id {
            try database.delete(BriefAccess.self, id: BriefAccess.key)
        }
    }

    private func workspaceFile() throws -> UInt64 {
        // A VACUUM INTO copy or replacement workspace carries private
        // records for recovery, but must never reactivate live access.
        let attributes = try FileManager.default.attributesOfItem(atPath: database.url.path)
        guard let inode = attributes[.systemFileNumber] as? NSNumber, inode.uint64Value > 0 else {
            throw DaymarkError("Could not verify this workspace for sharing.")
        }
        return inode.uint64Value
    }

    private func preferencesSequence() throws -> Int64? {
        guard let settings = try database.all(BriefSwitches.self, limit: 1).first else { return nil }
        return try database.proposalSequence(BriefSwitches.self, id: settings.id)
    }

    private func policySequence() throws -> Int64? {
        try database.proposalSequence(MemoryPolicy.self, id: MemoryPolicy.singleton)
    }

    @discardableResult
    public func share(_ reading: BriefReading, replacing previous: BriefAccess?, now: Date = Date()) throws -> BriefAccess {
        try database.transaction {
            let permissions = try policy()
            guard permissions.canShare, reading.text != nil,
                  try resolve(current(reading.review), policy: permissions) == reading,
                  try database.get(BriefAccess.self, id: BriefAccess.key) == previous else { throw briefReviewChanged }
            let start = BriefText.second(now)
            let next = BriefAccess(id: BriefAccess.key, revision: UUID(), brief: reading.id,
                                   briefRevision: reading.review.revision, preferences: try preferencesSequence(),
                                   policy: try policySequence(), workspace: try workspaceFile(),
                                   starts: start, ends: start.addingTimeInterval(1_800))
            try database.save(next)
            return next
        }
    }

    public func revoke(_ key: BriefAccess) throws {
        try database.transaction {
            guard key.id == BriefAccess.key, try database.get(BriefAccess.self, id: key.id) == key else {
                throw briefReviewChanged
            }
            try database.delete(BriefAccess.self, id: key.id)
        }
    }

    /// No identifiers, timestamps, names, requirements, checks or text cross
    /// the CLI/MCP boundary. Every call checks a fresh workspace snapshot.
    public func sharedCounts(now: Date = Date()) throws -> BriefCounts {
        do {
            return try database.memoryRead {
                let permissions = try policy()
                guard permissions.canShare, let key = try database.get(BriefAccess.self, id: BriefAccess.key),
                      key.id == BriefAccess.key, try workspaceFile() == key.workspace, key.starts <= now, now < key.ends,
                      key.ends.timeIntervalSince(key.starts) == 1_800,
                      try preferencesSequence() == key.preferences, try policySequence() == key.policy,
                      let item = try database.get(BriefReview.self, id: key.brief), key.briefRevision == item.revision else {
                    throw briefReviewChanged
                }
                try item.validate()
                let reading = try resolve(item, policy: permissions)
                guard reading.text != nil else { throw briefReviewChanged }
                return reading.counts
            }
        } catch {
            throw DaymarkError("Brief counts are unavailable. Review sharing in Check the brief on this Mac.")
        }
    }
}
