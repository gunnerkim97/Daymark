import Foundation

public enum RecallScope: Equatable, Sendable {
    case library
    case note(UUID)
    case task(UUID)
    case project(UUID)

    public init(noteID: UUID? = nil, taskID: UUID? = nil, projectID: UUID? = nil) throws {
        guard [noteID, taskID, projectID].compactMap({ $0 }).count <= 1 else {
            throw DaymarkError("Choose just one note, task or project to search.")
        }
        if let noteID { self = .note(noteID) }
        else if let taskID { self = .task(taskID) }
        else if let projectID { self = .project(projectID) }
        else { self = .library }
    }
}

public struct RecallHit: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case phrase, terms, titleAndText, title, tag, context
    }

    /// Direction and label are relative to the actual matched note.
    public struct Link: Codable, Equatable, Sendable {
        public let from: UUID
        public let fromTitle: String
        public let kind: LibraryConnection.Kind
        public let reason: String
    }

    public var id: String { citation.id }
    public let citation: RecallCitation
    public let kind: Kind
    public let highlights: [RecallRange]
    public let titleHighlights: [RecallRange]
    public let link: Link?
}

struct RecallCandidate {
    let note: Note
    let field: RecallCitation.Field
    let range: NSRange
    let kind: RecallHit.Kind
    let score: Int

    static func better(_ a: Self, _ b: Self) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.note.updatedAt != b.note.updatedAt { return a.note.updatedAt > b.note.updatedAt }
        if a.note.id != b.note.id { return a.note.id.uuidString < b.note.id.uuidString }
        return a.range.location < b.range.location
    }
}

public struct RecallPage: Codable, Equatable, Sendable {
    public let items: [RecallHit]
    public let total: Int
    public let matchingNotes: Int
    public let clippedNotes: Int
    public let nextOffset: Int?
    public let linked: [RecallHit]
}

/// One local search. Text is treated as data. Nothing here calls a provider,
/// changes a record or retains a separate index after the search completes.
public enum RecallSearch {
    public static func find(_ raw: String, notes: [Note], tasks: [WorkItem] = [], projects: [Project] = [],
                            scope: RecallScope = .library, includeLinks: Bool = false,
                            limit: Int = 8, offset: Int = 0) throws -> RecallPage {
        guard (1...24).contains(limit), (0...10_000_000).contains(offset) else {
            throw DaymarkError("Use 1 to 24 passages and a valid starting offset.")
        }
        let query = try RecallQuery(raw)
        let allowed: Set<UUID>?
        let focused: UUID?
        switch scope {
        case .library:
            allowed = nil
            focused = nil
        case .note(let id):
            guard notes.contains(where: { $0.id == id }) else { throw DaymarkError("This note is no longer available.") }
            allowed = nil
            focused = id
        case .task(let id):
            guard tasks.contains(where: { $0.id == id }) else { throw DaymarkError("This task is no longer available.") }
            allowed = [id]
            focused = nil
        case .project(let id):
            guard projects.contains(where: { $0.id == id }) else { throw DaymarkError("This project is no longer available.") }
            allowed = Set(tasks.lazy.filter { $0.projectID == id }.map(\.id))
            focused = nil
        }
        func eligible(_ note: Note) -> Bool {
            if let allowed, !note.relatedTaskIDs.contains(where: allowed.contains) { return false }
            return query.accepts(note)
        }

        var seen = Set<UUID>(), matched = Set<UUID>()
        var ranked = [RecallCandidate]()
        var clipped = 0
        for note in notes {
            try Task.checkCancellation()
            guard focused == nil || focused == note.id, seen.insert(note.id).inserted, eligible(note) else { continue }
            let matches = try query.candidates(note, maximum: focused == nil ? 3 : 256)
            if matches.clipped { clipped += 1 }
            if !matches.hits.isEmpty {
                matched.insert(note.id)
                ranked.append(contentsOf: matches.hits)
            }
        }
        ranked.sort(by: RecallCandidate.better)
        let slice = ranked.dropFirst(offset).prefix(limit)
        let next = offset + slice.count
        var versions = [UUID: String]()
        func result(_ candidate: RecallCandidate, link: RecallHit.Link? = nil) throws -> RecallHit {
            try Task.checkCancellation()
            let note = candidate.note
            let version = try versions[note.id] ?? RecallCitation.version(note)
            versions[note.id] = version
            let citation = try RecallCitation(note, version: version, field: candidate.field, range: candidate.range)
            return RecallHit(citation: citation, kind: candidate.kind, highlights: query.highlights(in: citation.quote),
                             titleHighlights: query.highlights(in: citation.title), link: link)
        }
        let items = try slice.map { try result($0) }
        var context = [RecallHit]()
        if includeLinks && !items.isEmpty {
            // Resolve ambiguous [[titles]] against *all* notes, then enforce the
            // task/project/tag boundary again before returning any source text.
            let library = LibraryIndex(notes: notes)
            var visited = matched
            var expanded = Set<UUID>()
            search: for root in items.map(\.citation) where expanded.insert(root.noteID).inserted {
                try Task.checkCancellation()
                for edge in library.related(to: root.noteID, includeSuggestions: false) {
                    guard !edge.isSuggestion, visited.insert(edge.id).inserted,
                          let note = library.note(edge.id), eligible(note),
                          let candidate = try query.initialPassage(note, kind: .context) else { continue }
                    let reason = RecallHit.Link(from: root.noteID, fromTitle: root.title, kind: edge.kind, reason: edge.reason)
                    context.append(try result(candidate, link: reason))
                    if context.count == 6 { break search }
                }
            }
        }
        return RecallPage(items: items, total: ranked.count, matchingNotes: matched.count, clippedNotes: clipped,
                          nextOffset: next < ranked.count ? next : nil, linked: context)
    }
}
