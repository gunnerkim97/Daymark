import Foundation

private struct WritingPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

public struct WritingService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    func disabled() throws -> Set<String> {
        try database.all(WritingPreferences.self, limit: 1).first?.disabled ?? []
    }

    /// Check both the writer's generation and the actual bytes. An imported
    /// record can carry an old generation but different text.
    func current(_ value: Manuscript) throws -> Bool {
        guard let stored = try database.get(Manuscript.self, id: value.id), stored.revision == value.revision else {
            return false
        }
        return try Database.encoder().encode(stored) == Database.encoder().encode(value)
    }

    func requireCurrent(_ value: Manuscript) throws {
        guard try current(value) else {
            throw DaymarkError("This manuscript changed. Reopen it before making this change.")
        }
    }

    @discardableResult
    public func save(_ draft: ManuscriptDraft, replacing original: Manuscript? = nil,
                     savingBefore label: String? = nil, now: Date = Date()) throws -> Manuscript {
        try database.transaction {
            if let original {
                try requireCurrent(original)
                try original.draft.validate()
            }
            let existing = Dictionary(uniqueKeysWithValues: (original?.draft.sources ?? []).map { ($0.id, $0) })
            for source in draft.sources where existing[source.id] != source {
                guard try !disabled().contains("library"),
                      let note = try database.get(Note.self, id: source.passage.noteID),
                      source.passage.matches(note) else {
                    throw DaymarkError("This passage changed. Select the text again from Library.")
                }
            }
            if let label, let original { try record(original, label: label, now: now) }
            return try persist(draft, replacing: original, now: now)
        }
    }

    /// A delayed write never wins over another editor. Save the complete
    /// local text under a fresh identity and let the caller flag the fork.
    public func autosave(_ draft: ManuscriptDraft, replacing original: Manuscript, now: Date = Date()) throws -> Manuscript {
        try database.transaction {
            guard draft.sources == original.draft.sources else {
                throw DaymarkError("Review changes to the source shelf first.")
            }
            if try current(original) { return try persist(draft, replacing: original, now: now) }
            var copy = draft
            copy.title = "Recovered — " + String(copy.title.prefix(125))
            if copy.title.utf8.count > 1200 { copy.title = "Recovered manuscript" }
            return try persist(copy, replacing: nil, now: now)
        }
    }

    func persist(_ draft: ManuscriptDraft, replacing original: Manuscript?, now: Date) throws -> Manuscript {
        let next = try Manuscript(id: original?.id ?? UUID(), draft: draft, now: now)
        if original == nil, try database.get(Manuscript.self, id: next.id) != nil {
            throw DaymarkError("Save a new copy again.")
        }
        // Closed proposals remain available for comparison. No invitation
        // survives an edit, even when the next edit restores identical prose.
        if let request = try database.get(WritingReview.self, id: next.id), request.proposal == nil {
            try database.delete(WritingReview.self, id: next.id)
        }
        try database.save(next)
        return next
    }

    @discardableResult
    private func record(_ manuscript: Manuscript, label: String, now: Date) throws -> ManuscriptVersion {
        let version = try ManuscriptVersion(manuscript, label: label, now: now)
        try database.save(version)
        return version
    }

    @discardableResult
    public func checkpoint(_ manuscript: Manuscript, label: String, now: Date = Date()) throws -> ManuscriptVersion {
        try database.transaction {
            try requireCurrent(manuscript)
            return try record(manuscript, label: label, now: now)
        }
    }

    private func requireVersion(_ version: ManuscriptVersion) throws {
        guard let stored = try database.get(ManuscriptVersion.self, id: version.id),
              try Database.encoder().encode(stored) == Database.encoder().encode(version) else {
            throw DaymarkError("The saved version changed. Open version history again.")
        }
    }

    @discardableResult
    public func restore(_ version: ManuscriptVersion, replacing original: Manuscript, now: Date = Date()) throws -> Manuscript {
        try database.transaction {
            try requireCurrent(original)
            try requireVersion(version)
            guard version.snapshot.id == original.id else { throw DaymarkError("Select a version of this manuscript.") }
            try record(original, label: "Before restore", now: now)
            return try persist(version.snapshot.draft, replacing: original, now: now)
        }
    }

    public func deleteVersion(_ version: ManuscriptVersion) throws {
        try database.transaction {
            try requireVersion(version)
            try database.delete(ManuscriptVersion.self, id: version.id)
        }
    }

    public func delete(_ manuscript: Manuscript, versions: Set<UUID>, review: WritingReview?) throws {
        try database.transaction {
            try requireCurrent(manuscript)
            let saved = try database.all(ManuscriptVersion.self).filter { $0.snapshot.id == manuscript.id }
            guard Set(saved.map(\.id)) == versions,
                  try database.get(WritingReview.self, id: manuscript.id) == review else {
                throw DaymarkError("Versions or review status changed. Check again before deleting.")
            }
            for version in saved { try database.delete(ManuscriptVersion.self, id: version.id) }
            try database.delete(WritingReview.self, id: manuscript.id)
            try database.delete(Manuscript.self, id: manuscript.id)
        }
    }

    /// Rebuild the proof after the save panel closes. Never silently switch
    /// to a newer document or transfer a newly edited excerpt.
    public func checkedMarkdown(_ proof: WritingProof) throws -> Data {
        try database.transaction {
            try requireCurrent(proof.manuscript)
            let disabled = try disabled()
            guard !disabled.contains("writing"), let reviewed = proof.markdown else {
                throw DaymarkError("Open Writing room and resolve the flagged citations first.")
            }
            let ids = Set(proof.references.map { $0.source.passage.noteID })
            let notes = try ids.compactMap { try database.get(Note.self, id: $0) }
            let checked = WritingProof(proof.manuscript, notes: disabled.contains("library") ? nil : notes,
                                       includeURLs: proof.includeURLs)
            guard let markdown = checked.markdown, markdown.utf8.elementsEqual(reviewed.utf8) else {
                throw DaymarkError("A source changed. Check the bibliography and preview again.")
            }
            return Data(markdown.utf8)
        }
    }
}
