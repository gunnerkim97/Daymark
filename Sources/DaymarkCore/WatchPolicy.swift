import Foundation

private struct WatchPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// Watchlist does not read Memory facts, claims, diary entries or model runs.
/// An explicit exclusion still applies to the underlying local records.
public struct WatchPolicy: Sendable {
    let disabled: Set<String>
    let excluded: Set<MemorySourceKey>

    public init(disabled: Set<String>, exclusions: Set<MemorySourceKey>) {
        self.disabled = disabled
        excluded = exclusions
    }

    static func read(_ db: Database) throws -> Self {
        let disabled = try db.all(WatchPreferences.self, limit: 1).first?.disabled ?? []
        guard !disabled.contains("watchlist") else { throw DaymarkError("Turn on Watchlist in Settings first.") }
        return Self(disabled: disabled, exclusions: try MemoryPolicy.current(db).exclusions)
    }

    func allows<T: Record>(_ record: T, _ module: String) -> Bool {
        !disabled.contains("watchlist") && !disabled.contains(module) && !excluded.contains(.init(record))
    }

    public func project(_ value: Project) -> Bool {
        allows(value, "projects") && !value.archived && value.sourceRunID == nil && MemoryScreen.allowed(value.name)
    }

    public func task(_ value: WorkItem) -> Bool {
        if let id = value.projectID, disabled.contains("projects") ||
            excluded.contains(.init(kind: Project.kind, id: id)) { return false }
        return allows(value, "tasks") && MemoryScreen.allowed(value.tags) && MemoryScreen.allowed(value.title)
    }

    /// A positive origin list excludes derived, private and model-created notes,
    /// including generated summaries whose original permissions may have changed.
    private static let origins: Set<String> = [
        "Personal", "Markdown", "Pasted text", "Selection", "Web article", "Example",
        ResearchSources.pdfOrigin, ResearchSources.paperOrigin
    ]

    func readable(_ note: Note, assigned: WorkItem?, permitDecision: Bool) -> Bool {
        guard allows(note, "library"), note.meeting == nil, note.digest == nil,
              MemoryScreen.allowed(note.tags), MemoryScreen.allowed(note.title) else { return false }
        if let id = note.taskID {
            guard let assigned, id == assigned.id, task(assigned) else { return false }
        }
        if let decision = note.decision {
            return permitDecision && decision.valid(in: note)
        }
        return Self.origins.contains(note.origin)
    }

    public func note(_ note: Note, assigned: WorkItem?) -> Bool {
        readable(note, assigned: assigned, permitDecision: false) && note.title.utf8.count <= 2_048
            && note.body.utf8.count <= WatchCapture.byteLimit && !note.title.contains(where: \.isNewline)
            && MemoryScreen.allowed(note.body) && MemoryScreen.allowed(note.sourceURL ?? "")
    }

    func source(_ id: UUID?, in db: Database) throws -> Note? {
        guard let id else { return nil }
        let failure = DaymarkError("This Library note is unavailable or private. Check its tags, size and access, or remove its saved copies.")
        guard !disabled.contains("library"), let item = try db.get(Note.self, id: id) else { throw failure }
        let assigned = try item.taskID.flatMap { try db.get(WorkItem.self, id: $0) }
        guard note(item, assigned: assigned) else { throw failure }
        return item
    }
}
