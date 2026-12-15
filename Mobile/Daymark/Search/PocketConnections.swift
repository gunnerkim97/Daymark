import Foundation

/// A disposable view of records on this device. Only the three displayed
/// types can be searched or participate in a path.
struct PocketConnections: Sendable {
    struct Input: Equatable, Sendable {
        let tasks: [WorkItem]
        let projects: [Project]
        let notes: [Note]
    }

    struct Match: Identifiable, Sendable {
        let vertex: WorkVertex
        let reason: String?
        var id: WorkReference { vertex.id }
    }

    struct Results: Sendable {
        var direct = [Match]()
        var linked = [Match]()
    }

    private struct Fields: Sendable {
        let title: String
        let tags: [String]
        let other: [String]

        func rank(_ tokens: [WorkspaceSearchToken], text: String) -> Int? {
            var result = 0
            for token in tokens {
                if !token.tag, let found = token.match(title) {
                    result += found.lowerBound == title.startIndex ? 90 : 70
                } else if tags.contains(where: { token.match($0) != nil }) {
                    result += 45
                } else if !token.tag, other.contains(where: { token.match($0) != nil }) {
                    result += 15
                } else { return nil }
            }
            if title.compare(text, options: WorkspaceSearchToken.options) == .orderedSame { result += 300 }
            return result
        }
    }

    let id = UUID()
    let vertices: [WorkReference: WorkVertex]
    let adjacent: [WorkReference: [WorkNeighbor]]
    let start: WorkReference?
    private let fields: [WorkReference: Fields]
    private let ordered: [WorkVertex]

    init(_ input: Input) throws {
        var nodes = [WorkReference: WorkVertex]()
        var fields = [WorkReference: Fields]()
        var edges = Set<WorkEdge>()

        func add(_ ref: WorkReference, _ title: String, _ detail: String, _ date: Date,
                 tags: [String] = [], other: [String]) {
            let label = title.prefix(240).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            nodes[ref] = WorkVertex(id: ref, title: label.isEmpty ? "Untitled \(ref.kind.label.lowercased())" : label,
                                    detail: detail, date: date)
            fields[ref] = Fields(title: title, tags: tags, other: other)
        }

        func link(_ ref: WorkReference, _ kind: WorkEdge.Kind, _ type: WorkReference.Kind, _ id: UUID?) {
            guard let id else { return }
            let target = WorkReference(type, id)
            guard target != ref else { return }
            edges.insert(WorkEdge(from: ref, to: target, relation: kind))
        }

        for project in input.projects {
            try Task.checkCancellation()
            add(.init(.project, project.id), project.name, project.archived ? "Archived" : "Active",
                project.createdAt, other: [project.details])
        }
        for task in input.tasks where Self.visible(task.tags) {
            try Task.checkCancellation()
            let ref = WorkReference(.task, task.id)
            add(ref, task.title, task.progressLabel, task.completedAt ?? task.createdAt,
                tags: task.tags, other: [task.notes] + task.steps.map(\.title))
            link(ref, .member, .project, task.projectID)
            link(ref, .successor, .task, task.nextID)
            for dependency in task.waitsFor { link(ref, .prerequisite, .task, dependency) }
        }

        // Resolve written references against the whole library before
        // filtering. Removing one of two equal titles must not create a link.
        try Task.checkCancellation()
        let library = LibraryIndex(notes: input.notes)
        for note in input.notes where Self.visible(note.tags) {
            try Task.checkCancellation()
            let ref = WorkReference(.note, note.id)
            add(ref, note.title, String(note.origin.prefix(60)), note.updatedAt,
                tags: note.tags, other: [note.origin, note.body])
            link(ref, .attached, .task, note.taskID)
            if let meeting = note.displayMeeting {
                for action in meeting.actions { link(ref, .action, .task, action.taskID) }
                if let prep = meeting.preparation {
                    link(ref, .attached, .project, prep.projectID)
                    for id in prep.taskIDs { link(ref, .attached, .task, id) }
                }
            }
            let citations = Set(note.decision?.sources.map(\.id) ?? [])
            let explicit = Set(note.links)
            for target in library.targets(of: note.id).union(citations) {
                if citations.contains(target) { link(ref, .cites, .note, target) }
                else if target != note.decision?.previousID {
                    link(ref, explicit.contains(target) ? .link : .reference, .note, target)
                }
            }
            link(ref, .replaces, .note, note.decision?.previousID)
        }

        var groups = [WorkReference: [WorkReference: [WorkEdge]]]()
        for edge in edges where nodes[edge.from] != nil && nodes[edge.to] != nil {
            try Task.checkCancellation()
            groups[edge.from, default: [:]][edge.to, default: []].append(edge)
            groups[edge.to, default: [:]][edge.from, default: []].append(edge)
        }
        let ordered = nodes.values.sorted(by: Self.recent)
        self.ordered = ordered
        self.vertices = nodes
        self.fields = fields
        self.start = ordered.max { (groups[$0.id]?.count ?? 0) < (groups[$1.id]?.count ?? 0) }?.id
        self.adjacent = try groups.mapValues { neighbors in
            try Task.checkCancellation()
            return neighbors.compactMap { key, values -> WorkNeighbor? in
                guard let node = nodes[key] else { return nil }
                let edges = values.sorted {
                    if $0.relation != $1.relation { return $0.relation.rawValue < $1.relation.rawValue }
                    return $0.from != key && $1.from == key
                }
                return WorkNeighbor(vertex: node, edges: edges)
            }.sorted { Self.recent($0.vertex, $1.vertex) }
        }
    }

    private static func visible(_ tags: [String]) -> Bool {
        !tags.contains { raw in
            let tag = raw.folding(options: [.widthInsensitive, .caseInsensitive], locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "#" || $0.isWhitespace }
            return ["비공개", "private", "no-memory"].contains(String(tag))
        }
    }

    private static func recent(_ a: WorkVertex, _ b: WorkVertex) -> Bool {
        if a.date != b.date { return (a.date ?? .distantPast) > (b.date ?? .distantPast) }
        if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
        if a.title != b.title { return a.title < b.title }
        return a.id.id.uuidString < b.id.id.uuidString
    }

    /// Use the same privacy-filtered graph as text search. No extra database
    /// reads or following links to fetch another record's fields.
    func meaningExcerpts(kind: WorkReference.Kind?, limit: Int) throws -> [(WorkVertex, String)] {
        var excerpts = [(WorkVertex, String)]()
        for vertex in ordered {
            try Task.checkCancellation()
            guard excerpts.count < limit else { break }
            guard kind == nil || vertex.kind == kind, let field = fields[vertex.id] else { continue }
            // Notes store [origin, body], tasks [notes, steps…], projects [details].
            let body = vertex.kind == .note ? field.other.last : field.other.first
            let title = String(field.title.unicodeScalars.prefix(120))
            let excerpt = title + " " + String((body ?? "").unicodeScalars.prefix(239 - title.unicodeScalars.count))
            excerpts.append((vertex, excerpt.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return excerpts
    }

    /// Only offer a different keyboard layout if the proposed query would
    /// return a visible result. Applying it is a separate, explicit action.
    func keyboardRepair(_ text: String, kind: WorkReference.Kind?) throws -> KeyboardLayoutRecovery.Suggestion? {
        guard text.utf8.count <= 192 else { return nil }
        for suggestion in KeyboardLayoutRecovery.suggestions(for: text, limit: 2) {
            try Task.checkCancellation()
            let hits = try search(suggestion.result, kind: kind)
            if !hits.direct.isEmpty || !hits.linked.isEmpty { return suggestion }
        }
        return nil
    }

    /// Scope the destinations, leaving other visible kinds eligible to
    /// explain a connection. Never show a second row for a literal match.
    func search(_ raw: String, kind: WorkReference.Kind?) throws -> Results {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = text.prefix(1024).split(whereSeparator: \.isWhitespace).prefix(16).map { WorkspaceSearchToken(String($0)) }
        var result = Results()
        if terms.isEmpty {
            for vertex in ordered where kind == nil || vertex.kind == kind {
                result.direct.append(Match(vertex: vertex, reason: nil))
                if result.direct.count == 30 { break }
            }
            return result
        }
        var matches = [(vertex: WorkVertex, rank: Int)]()
        for vertex in ordered {
            try Task.checkCancellation()
            if let score = fields[vertex.id]?.rank(terms, text: text) {
                matches.append((vertex, score))
            }
        }
        matches.sort { $0.rank > $1.rank }
        var seen = Set(matches.map(\.vertex.id))
        for (vertex, _) in matches {
            try Task.checkCancellation()
            if (kind == nil || vertex.kind == kind), result.direct.count < 50 {
                result.direct.append(Match(vertex: vertex, reason: nil))
            }
            if result.linked.count < 20 {
                for neighbor in adjacent[vertex.id] ?? [] {
                    try Task.checkCancellation()
                    guard kind == nil || neighbor.vertex.kind == kind, seen.insert(neighbor.id).inserted,
                          let edge = neighbor.edges.first else { continue }
                    let reason = edge.label(from: neighbor.id) + " " + vertex.title
                    result.linked.append(Match(vertex: neighbor.vertex, reason: reason))
                    if result.linked.count == 20 { break }
                }
            }
            if result.direct.count == 50 && result.linked.count == 20 { break }
        }
        return result
    }
}
