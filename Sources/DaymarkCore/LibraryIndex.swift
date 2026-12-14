import Foundation

/// A directed relationship as seen from the currently open note.
public struct LibraryConnection: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case link, backlink, reciprocal, reference, mentionedBy, sharedTask, sharedTag
    }

    public let id: UUID
    public let title: String
    public let kind: Kind
    public let reason: String
    public var isSuggestion: Bool { kind == .sharedTask || kind == .sharedTag }
}

/// The bounded value passed to agent tools. It deliberately omits the full note and all other links.
public struct LibraryExcerpt: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let excerpt: String
    public let sourceURL: String?
    public let taskID: UUID?
    public let origin: String
    public let updatedAt: Date
    public let reason: String
}

public struct LibraryIndex: Sendable {
    public let notes: [Note]
    private let byID: [UUID: Note]
    private let titles: [String: [UUID]]
    private let tags: [String: [UUID]]
    private let tasks: [UUID: [UUID]]
    private let outgoing: [UUID: Set<UUID>]
    private let incoming: [UUID: Set<UUID>]
    private let unresolved: [UUID: Int]
    private let written: [UUID: [String: UUID]]

    /// Construct a read-only snapshot. No model call, network access or persistence side effect.
    public init(notes records: [Note]) {
        var seen = Set<UUID>()
        let notes = records.filter { seen.insert($0.id).inserted }.sorted(by: Self.recentFirst)
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        var titles = [String: [UUID]](), tags = [String: [UUID]](), tasks = [UUID: [UUID]]()
        for note in notes {
            titles[Self.key(note.title), default: []].append(note.id)
            for taskID in note.relatedTaskIDs { tasks[taskID, default: []].append(note.id) }
            for tag in note.tags where !Self.key(tag).isEmpty {
                tags[Self.key(tag), default: []].append(note.id)
            }
        }

        var outgoing = [UUID: Set<UUID>](), incoming = [UUID: Set<UUID>]()
        var unresolved = [UUID: Int]()
        var written = [UUID: [String: UUID]]()
        for note in notes {
            var destinations = Set(note.links.filter { byID[$0] != nil })
            var missing = Set<String>()
            WrittenLink.scan(note.body) { match in
                if let id = Self.resolve(match.key, source: note, titles: titles, byID: byID) {
                    destinations.insert(id)
                    written[note.id, default: [:]][match.key] = id
                } else { missing.insert(match.key) }
            }
            if !missing.isEmpty { unresolved[note.id] = missing.count }
            destinations.remove(note.id)
            outgoing[note.id] = destinations
            for destination in destinations { incoming[destination, default: []].insert(note.id) }
        }
        self.notes = notes
        self.byID = byID
        self.titles = titles
        self.tags = tags
        self.tasks = tasks
        self.outgoing = outgoing
        self.incoming = incoming
        self.unresolved = unresolved
        self.written = written
    }

    public func note(_ id: UUID) -> Note? { byID[id] }
    func targets(of id: UUID) -> Set<UUID> { outgoing[id] ?? [] }

    public func resolve(title: String) -> UUID? {
        guard let matches = titles[Self.key(title)], matches.count == 1 else { return nil }
        return matches.first
    }

    public func resolve(title: String, from sourceID: UUID) -> UUID? {
        written[sourceID]?[Self.key(title)]
    }

    static func resolve(_ key: String, source: Note, titles: [String: [UUID]], byID: [UUID: Note]) -> UUID? {
        if let choice = source.referenceChoices?[key] {
            return choice != source.id && byID[choice] != nil ? choice : nil
        }
        guard let matches = titles[key], matches.count == 1, let id = matches.first, id != source.id else { return nil }
        return id
    }

    public func unresolvedCount(for id: UUID) -> Int { unresolved[id] ?? 0 }

    public func linkedCount(for id: UUID) -> Int {
        (outgoing[id] ?? []).union(incoming[id] ?? []).count
    }

    /// Suggestions never become persisted links just because two notes share a tag.
    public func related(to id: UUID, includeSuggestions: Bool = true) -> [LibraryConnection] {
        related(to: id, includeSuggestions: includeSuggestions, limit: .max)
    }

    /// Return a prefix in the same evidence-first order as the full list.
    public func related(to id: UUID, includeSuggestions: Bool = true, limit: Int) -> [LibraryConnection] {
        guard limit > 0, let root = byID[id] else { return [] }
        let out = outgoing[id] ?? [], back = incoming[id] ?? []
        let stored = Set(root.links)
        let chosen = root.referenceChoices.map { Set($0.values) } ?? []
        var results: [LibraryConnection] = []
        func append(_ ids: Set<UUID>, _ kind: LibraryConnection.Kind, _ reason: String) {
            guard results.count < limit else { return }
            for other in ids.compactMap({ byID[$0] }).sorted(by: Self.recentFirst).prefix(limit - results.count) {
                var label = reason
                if kind == .reference && chosen.contains(other.id) {
                    label = "Chosen for a written link"
                } else if kind == .mentionedBy && other.referenceChoices?.values.contains(root.id) == true {
                    label = "Chosen by this note"
                }
                if kind == .link || kind == .backlink || kind == .reciprocal {
                    if root.decision?.previousID == other.id { label = "Previous decision" }
                    else if other.decision?.previousID == root.id { label = "Later decision" }
                    else if root.decision?.sources.contains(where: { $0.id == other.id }) == true { label = "Cited as evidence" }
                    else if other.decision?.sources.contains(where: { $0.id == root.id }) == true { label = "Cited by decision" }
                }
                results.append(.init(id: other.id, title: other.title, kind: kind, reason: label))
            }
        }
        let forwardOnly = out.subtracting(back), reverseOnly = back.subtracting(out)
        append(out.intersection(back), .reciprocal, "Linked both ways")
        append(forwardOnly.intersection(stored), .link, "Linked note")
        append(forwardOnly.subtracting(stored), .reference, "Referenced in text")
        let backlinks = reverseOnly.filter { byID[$0]?.links.contains(id) == true }
        append(backlinks, .backlink, "Links here")
        append(reverseOnly.subtracting(backlinks), .mentionedBy, "Mentions this note")

        guard includeSuggestions, results.count < limit else { return results }
        var seen = out.union(back)
        seen.insert(id)
        // Both buckets are built in recentFirst order. Walk them in place
        // so a popular tag never needs a second sort of full note records.
        func suggest(_ ids: [UUID], _ kind: LibraryConnection.Kind, _ reason: String) {
            for candidate in ids where seen.insert(candidate).inserted {
                guard let peer = byID[candidate] else { continue }
                results.append(.init(id: peer.id, title: peer.title, kind: kind, reason: reason))
                if results.count == limit { return }
            }
        }
        for taskID in root.relatedTaskIDs {
            suggest(tasks[taskID] ?? [], .sharedTask, "Same task")
            if results.count == limit { return results }
        }
        for tag in root.tags {
            if root.decision != nil, Self.key(tag) == "decision" { continue }
            suggest(tags[Self.key(tag)] ?? [], .sharedTag, "Also tagged #\(tag)")
            if results.count == limit { return results }
        }
        return results
    }

    /// All terms must match. #project restricts a term to matching tag prefixes.
    public func search(_ query: String, limit: Int = 50) -> [Note] {
        guard limit > 0 else { return [] }
        let terms = Self.terms(in: query)
        guard !terms.isEmpty else { return Array(notes.prefix(limit)) }
        return Array(Self.ranked(notes, terms: terms).prefix(limit))
    }

    /// The optional IDs define the roots. Search terms rank records inside this scope.
    /// Without IDs, a nonempty search is required. Never traverse a suggestion or a second hop.
    /// characterLimit budgets all free text, including source URLs and titles, in Swift Characters.
    public func context(query: String, taskID: UUID? = nil, noteID: UUID? = nil,
                        limit: Int = 6, characterLimit: Int = 4000) -> [LibraryExcerpt] {
        let count = min(limit, 16)
        var remaining = min(characterLimit, 32_000)
        guard remaining > 0, count > 0 else { return [] }

        let terms = Self.terms(in: query)
        let source: [Note]
        let reason: String
        if let noteID {
            guard let note = byID[noteID], taskID.map(note.relatedTaskIDs.contains) ?? true else { return [] }
            source = [note]
            reason = "Selected note"
        } else if let taskID {
            source = (tasks[taskID] ?? []).compactMap { byID[$0] }
            reason = "Attached to task"
        } else {
            guard !terms.isEmpty else { return [] }
            source = Self.ranked(notes, terms: terms)
            reason = "Search result"
        }

        var candidates: [(Note, String)] = []
        var selected = Set<UUID>()
        func add(_ note: Note, _ why: String) {
            if candidates.count < count, selected.insert(note.id).inserted {
                candidates.append((note, why))
            }
        }
        if (taskID != nil || noteID != nil) && !terms.isEmpty {
            for note in Self.ranked(source, terms: terms).prefix(count) { add(note, reason) }
        }
        for note in source.prefix(count) { add(note, reason) }
        let roots = candidates.map(\.0)
        for root in roots where candidates.count < count {
            for neighbor in related(to: root.id, includeSuggestions: false) {
                if let note = byID[neighbor.id] {
                    add(note, "\(neighbor.reason) with “\(root.title.prefix(80))”")
                }
                if candidates.count == count { break }
            }
        }

        let log = candidates.contains { $0.0.decision != nil } ? DecisionIndex(notes: notes) : nil
        var result: [LibraryExcerpt] = []
        for (offset, candidate) in candidates.enumerated() {
            let (note, why) = candidate
            let title = String(note.title.prefix(160))
            let origin = log?.contextLabel(note) ?? String(note.origin.prefix(80))
            let fixed = title.count + why.count + origin.count
            guard remaining >= fixed else { continue }
            remaining -= fixed
            // An incomplete URL is misleading. Omit it if it would exhaust the excerpt budget.
            let sourceURL = note.sourceURL.flatMap {
                $0.utf8.count <= 2048 && $0.count <= remaining / 2 ? $0 : nil
            }
            remaining -= sourceURL?.count ?? 0
            let allowance = remaining / (candidates.count - offset)
            let text = Self.snippet(note.body, terms: terms, length: allowance)
            remaining -= text.count
            result.append(.init(id: note.id, title: title, excerpt: text, sourceURL: sourceURL,
                                taskID: taskID.flatMap { note.relatedTaskIDs.contains($0) ? $0 : nil } ?? note.taskID, origin: origin, updatedAt: note.updatedAt, reason: why))
        }
        return result
    }

    public static func snippet(_ body: String, query: String = "", length: Int = 140) -> String {
        snippet(body, terms: terms(in: query), length: length)
    }

    static func key(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func recentFirst(_ a: Note, _ b: Note) -> Bool {
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        return a.id.uuidString < b.id.uuidString
    }

    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    private static func terms(in query: String) -> [String] {
        query.prefix(1024).split(whereSeparator: \.isWhitespace).prefix(24).map(String.init)
    }

    private static func ranked(_ source: [Note], terms: [String]) -> [Note] {
        var hits: [(note: Note, score: Int)] = []
        outer: for note in source {
            if Task.isCancelled { return [] }
            var score = 0
            for term in terms {
                let tagged = term.hasPrefix("#")
                let token = tagged ? String(term.dropFirst()) : term
                func contains(_ text: String) -> Bool { text.range(of: token, options: options) != nil }
                if tagged {
                    guard note.tags.contains(where: {
                        token.isEmpty || $0.range(of: token, options: options.union(.anchored)) != nil
                    }) else { continue outer }
                    score += 6
                } else if note.title.compare(token, options: options) == .orderedSame {
                    score += 12
                } else if contains(note.title) {
                    score += 8
                } else if note.tags.contains(where: contains) {
                    score += 5
                } else if contains(note.sourceURL ?? "") || contains(note.origin) {
                    score += 3
                } else if contains(note.body) {
                    score += 1
                } else {
                    continue outer
                }
            }
            hits.append((note, score))
        }
        return hits.sorted {
            $0.score == $1.score ? recentFirst($0.note, $1.note) : $0.score > $1.score
        }.map(\.note)
    }

    private static func snippet(_ body: String, terms: [String], length: Int) -> String {
        guard length > 0 else { return "" }
        var start = body.startIndex
        for term in terms where !term.hasPrefix("#") {
            if let match = body.range(of: term, options: options) {
                start = body.index(match.lowerBound, offsetBy: -min(length / 4, 90),
                                   limitedBy: body.startIndex) ?? body.startIndex
                break
            }
        }
        let leading = start == body.startIndex ? "" : "…"
        let clip = body[start...].prefix(length - leading.count)
        let text = clip.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if clip.endIndex < body.endIndex {
            return String((leading + text).prefix(length - 1)) + "…"
        }
        return leading + text
    }
}
