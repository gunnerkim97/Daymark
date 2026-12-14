import Foundation

/// The unit of review is a spelling within one note. A different note using
/// the same spelling can point to a different document.
public struct ReferenceAudit: Sendable {
    public enum State: String, CaseIterable, Sendable, Codable {
        case ambiguous, missing, chosen, automatic
        public var needsReview: Bool { self == .ambiguous || self == .missing }
        public var label: String {
            switch self {
            case .ambiguous: "Multiple matches"
            case .missing: "Missing"
            case .chosen: "Chosen"
            case .automatic: "By title"
            }
        }
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        public struct ID: Hashable, Sendable {
            public let noteID: UUID
            public let name: String
        }
        public let id: ID
        public let text: String
        public let line: Int
        public let range: NSRange
        public let state: State
        public let choice: UUID?
        public let destination: UUID?
        public let matches: Int
        public fileprivate(set) var occurrences = 1
        public func matchesTitle(of note: Note) -> Bool { LibraryIndex.key(note.title) == id.name }
    }

    public let entries: [Entry]
    public let notes: [Note]
    private let byID: [UUID: Note]
    private let titles: [String: [UUID]]

    public init(notes records: [Note]) {
        var seen = Set<UUID>()
        let notes = records.filter { seen.insert($0.id).inserted }.sorted(by: LibraryIndex.recentFirst)
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        var titles = [String: [UUID]]()
        for note in notes { titles[LibraryIndex.key(note.title), default: []].append(note.id) }
        var entries = [Entry]()
        for note in notes {
            var existing = [String: Int]()
            let own = LibraryIndex.key(note.title)
            WrittenLink.scan(note.body) { item in
                if let i = existing[item.key] {
                    entries[i].occurrences += 1
                    return
                }
                let count = titles[item.key]?.count ?? 0
                let chosen = note.referenceChoices?[item.key]
                let target = LibraryIndex.resolve(item.key, source: note, titles: titles, byID: byID)
                let state: State
                if chosen != nil { state = target == nil ? .missing : .chosen }
                else if target != nil { state = .automatic }
                else { state = count > 1 ? .ambiguous : .missing }
                existing[item.key] = entries.count
                entries.append(.init(id: .init(noteID: note.id, name: item.key), text: item.text, line: item.line,
                    range: item.range, state: state, choice: chosen, destination: target,
                    matches: count - (own == item.key ? 1 : 0)))
            }
        }
        self.notes = notes
        self.byID = byID
        self.titles = titles
        self.entries = entries
    }

    public func note(_ id: UUID) -> Note? { byID[id] }

    public func sharesTitle(_ note: Note) -> Bool {
        (titles[LibraryIndex.key(note.title)]?.count ?? 0) > 1
    }

    public func entry(source: UUID, title: String) -> Entry? {
        let id = Entry.ID(noteID: source, name: LibraryIndex.key(title))
        return entries.first { $0.id == id }
    }

    public func matches(for entry: Entry) -> [UUID] {
        (titles[entry.id.name] ?? []).filter { $0 != entry.id.noteID }
    }

    public static func context(for entry: Entry, in source: Note) -> (before: String, after: String) {
        let body = source.body
        guard source.id == entry.id.noteID, let range = Range(entry.range, in: body),
              body[range].hasPrefix("[["), body[range].hasSuffix("]]"),
              LibraryIndex.key(String(body[range].dropFirst(2).dropLast(2))) == entry.id.name else { return ("", "") }
        let before = body[..<range.lowerBound].suffix(85)
        let after = body[range.upperBound...].prefix(100)
        let start = before.lastIndex(where: \.isNewline).map { before.index(after: $0) } ?? before.startIndex
        return (String(before[start...]), String(after.prefix(while: { !$0.isNewline })))
    }

    public func filtered(state: State? = nil, source: UUID? = nil, query: String = "") -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter {
            (source == nil || $0.id.noteID == source) && (state == nil || $0.state == state) &&
                (term.isEmpty || $0.text.localizedStandardContains(term) || note($0.id.noteID)?.title.localizedStandardContains(term) == true)
        }
    }

    /// Duplicate titles are shown first. A person can still search for an
    /// unrelated title, for example after the original document was renamed.
    public func candidates(for entry: Entry, query: String, limit: Int = 40) -> [Note] {
        guard limit > 0 else { return [] }
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func allowed(_ item: Note) -> Bool {
            item.id != entry.id.noteID && item.id != entry.choice && (clean.isEmpty ||
                item.title.localizedStandardContains(clean) || item.id.uuidString.localizedStandardContains(clean) ||
                item.tags.contains { $0.localizedStandardContains(clean) })
        }
        var result = [Note]()
        for id in titles[entry.id.name] ?? [] {
            if let candidate = byID[id], allowed(candidate) { result.append(candidate) }
            if result.count == limit { return result }
        }
        for candidate in notes where allowed(candidate) && LibraryIndex.key(candidate.title) != entry.id.name {
            result.append(candidate)
            if result.count == limit { break }
        }
        return result
    }

    public func preview(source id: UUID, title: String, target: UUID?) throws -> ReferenceChange {
        guard let source = byID[id], let entry = entry(source: id, title: title) else {
            throw DaymarkError("This written link is no longer present. Review the note again.")
        }
        guard target != entry.choice else {
            throw DaymarkError(target == nil ? "This link already uses title matching." : "This choice is already saved.")
        }
        guard target != id else { throw DaymarkError("Choose a different note as the destination.") }
        if let target, byID[target] == nil { throw DaymarkError("The selected destination is no longer available.") }
        let matching = titles[entry.id.name] ?? []
        let automatic = matching.count == 1 && matching.first != id ? matching.first : nil
        let after = (target ?? automatic).flatMap(note)
        let state: State = target != nil ? .chosen : automatic != nil ? .automatic : matching.count > 1 ? .ambiguous : .missing
        guard target == nil || entry.choice != nil || (source.referenceChoices?.count ?? 0) < 5000 else {
            throw DaymarkError("This note already has 5,000 choices.")
        }
        return try ReferenceChange(source: source, entry: entry, previous: entry.destination.flatMap(note), target: target,
                                   next: after, state: state, matching: matching)
    }
}
