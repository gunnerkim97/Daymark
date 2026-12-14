import Foundation

/// A compact, read-only view of one note at a distance from the selected start.
public struct MemoryPathNode: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let excerpt: String
    public let origin: String
    public let sourceURL: String?
    public let updatedAt: Date
    public let depth: Int
}

/// Direction is measured along the walk. A backlink means the destination
/// note points to the preceding one. Suggestions never become saved links.
public struct MemoryPathEdge: Codable, Equatable, Sendable {
    public let from: UUID
    public let to: UUID
    public let kind: LibraryConnection.Kind
    public let reason: String
    public let isSuggestion: Bool
    public let sharedTaskID: UUID?
    /// The matched spelling on the previous note, bounded like the reason.
    public let sharedTag: String?
}

public struct MemoryPathResult: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case found, disconnected, hopLimit, searchLimit
    }
    public let status: Status
    public let from: UUID
    public let to: UUID
    public let notes: [MemoryPathNode]
    public let edges: [MemoryPathEdge]
    public let suggestionCount: Int
    public let hops: Int?
    public let maxHops: Int
}

public struct MemoryPathCluster: Codable, Equatable, Sendable {
    public let start: UUID
    public let notes: [MemoryPathNode]
    /// One connecting edge per discovered neighbor, ordered like notes.dropFirst().
    public let edges: [MemoryPathEdge]
    public let hasMore: Bool
    public let maxHops: Int
}

/// The saved-link pass delegates all resolution, ambiguity, and ordering rules
/// to the Library. A second pass can include shared tags or *existing* tasks.
/// These group indexes keep a popular tag linear in the number of members.
public struct MemoryPathIndex: Sendable {
    public let library: LibraryIndex
    private let tags: [String: [UUID]]
    private let taskNames: [UUID: String]
    private let tasks: [UUID: [UUID]]

    public init(library: LibraryIndex, tasks work: [WorkItem] = []) {
        self.library = library
        let names = Dictionary(work.map { ($0.id, String($0.title.prefix(120))) }, uniquingKeysWith: { first, _ in first })
        self.taskNames = names
        var tags = [String: [UUID]](), tasks = [UUID: [UUID]]()
        for note in library.notes {
            for id in note.relatedTaskIDs where names[id] != nil { tasks[id, default: []].append(note.id) }
            var seen = Set<String>()
            for text in note.tags {
                let tag = Self.key(text)
                if !tag.isEmpty, seen.insert(tag).inserted { tags[tag, default: []].append(note.id) }
            }
        }
        self.tags = tags
        self.tasks = tasks
    }

    /// An authored route has priority even if there is a one-step suggested
    /// shortcut. At equal distance, keep the Library's stable discovery order.
    public func route(from start: UUID, to end: UUID, includeSuggestions: Bool = false,
                      maxHops: Int = 8) throws -> MemoryPathResult {
        try validate(start, maxHops: maxHops)
        guard library.note(end) != nil else { throw DaymarkError("The destination note is unavailable.") }
        var trace = try walk(from: start, to: end, maxHops: maxHops, limit: 4096, suggestions: false)
        if includeSuggestions && trace.status != .found && trace.status != .searchLimit {
            trace = try walk(from: start, to: end, maxHops: maxHops, limit: 4096, suggestions: true)
        }
        guard trace.status == .found else {
            // Failed searches disclose no text from branches that were examined.
            return MemoryPathResult(status: trace.status, from: start, to: end, notes: [], edges: [],
                                    suggestionCount: 0, hops: nil, maxHops: maxHops)
        }
        var reversed = [MemoryPathEdge]()
        var cursor = end
        while let edge = trace.parent[cursor] {
            reversed.append(edge)
            cursor = edge.from
        }
        let edges = Array(reversed.reversed())
        let nodes = ([start] + edges.map(\.to)).compactMap { node($0, in: trace) }
        return MemoryPathResult(status: .found, from: start, to: end, notes: nodes, edges: edges,
                                suggestionCount: edges.filter(\.isSuggestion).count, hops: edges.count, maxHops: maxHops)
    }

    /// Suggested destinations for a picker. Each is a direct peer and each
    /// has its own reason. Only groups shared with the root are considered.
    public func suggestions(around id: UUID, limit: Int = 8) -> [LibraryConnection] {
        guard let note = library.note(id), limit > 0 else { return [] }
        var seen = Set(library.related(to: id, includeSuggestions: false).map(\.id))
        seen.insert(id)
        var result = [LibraryConnection]()
        func add(_ ids: [UUID], kind: LibraryConnection.Kind, reason: String) {
            for other in ids {
                if result.count >= min(24, limit) { break }
                guard seen.insert(other).inserted, let peer = library.note(other) else { continue }
                result.append(LibraryConnection(id: other, title: String(peer.title.prefix(180)), kind: kind, reason: reason))
            }
        }
        for task in note.relatedTaskIDs {
            guard let title = taskNames[task] else { continue }
            add(tasks[task] ?? [], kind: .sharedTask, reason: "Shared task “\(title)”")
        }
        var included = Set<String>()
        for text in note.tags {
            let key = Self.key(text)
            guard !key.isEmpty, included.insert(key).inserted else { continue }
            add(tags[key] ?? [], kind: .sharedTag, reason: Self.tagReason(text))
            if result.count >= min(24, limit) { break }
        }
        return result
    }

    private static func tagReason(_ tag: String) -> String {
        "Shared tag #" + String(tag.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
    }

    /// Breadth-first tree of confirmed connections. Additional cross-links are
    /// intentionally omitted. The limit includes the root.
    public func cluster(around id: UUID, maxHops: Int = 4, limit: Int = 24) throws -> MemoryPathCluster {
        try validate(id, maxHops: maxHops)
        guard (1...128).contains(limit) else { throw DaymarkError("Choose a cluster size between 1 and 128 notes.") }
        let trace = try walk(from: id, to: nil, maxHops: maxHops, limit: limit, suggestions: false)
        return MemoryPathCluster(start: id, notes: trace.queue.compactMap { node($0, in: trace) },
                                 edges: trace.queue.compactMap { trace.parent[$0] },
                                 hasMore: trace.status != .disconnected, maxHops: maxHops)
    }

    private func validate(_ id: UUID, maxHops: Int) throws {
        guard library.note(id) != nil else { throw DaymarkError("The starting note is unavailable.") }
        guard (1...12).contains(maxHops) else { throw DaymarkError("Choose a maximum of 1 to 12 steps.") }
    }

    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func node(_ id: UUID, in trace: Trace) -> MemoryPathNode? {
        guard let note = library.note(id), let depth = trace.depth[id] else { return nil }
        let source = note.sourceURL.flatMap { $0.utf8.count <= 2048 ? LibraryDocuments.website($0)?.absoluteString : nil }
        return MemoryPathNode(id: id, title: String(note.title.prefix(180)), excerpt: LibraryIndex.snippet(note.body, length: 180),
                              origin: String(note.origin.prefix(80)), sourceURL: source, updatedAt: note.updatedAt, depth: depth)
    }

    private struct Trace {
        let target: UUID?
        let limit: Int
        let maxHops: Int
        var queue = [UUID]()
        var depth = [UUID: Int]()
        var parent = [UUID: MemoryPathEdge]()
        var status = MemoryPathResult.Status.disconnected
        var checked = 0

        /// Return true to stop the traversal. An actual unvisited neighbor
        /// beyond the depth bound distinguishes a cutoff from disconnection.
        mutating func visit(_ id: UUID, from previous: UUID, kind: LibraryConnection.Kind,
                            reason: String, taskID: UUID? = nil, tag: String? = nil) -> Bool {
            checked += 1
            guard checked <= 48_000 else { status = .searchLimit; return true }
            guard depth[id] == nil, let level = depth[previous] else { return false }
            guard level < maxHops else { status = .hopLimit; return false }
            guard queue.count < limit else { status = .searchLimit; return true }
            depth[id] = level + 1
            parent[id] = MemoryPathEdge(from: previous, to: id, kind: kind, reason: reason,
                                        isSuggestion: kind == .sharedTag || kind == .sharedTask,
                                        sharedTaskID: taskID, sharedTag: tag.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) })
            queue.append(id)
            if id == target { status = .found; return true }
            return false
        }
    }

    private func walk(from start: UUID, to end: UUID?, maxHops: Int, limit: Int, suggestions: Bool) throws -> Trace {
        var trace = Trace(target: end, limit: limit, maxHops: maxHops)
        trace.queue.append(start)
        trace.depth[start] = 0
        if start == end { trace.status = .found; return trace }
        var expandedTags = Set<String>(), expandedTasks = Set<UUID>()
        var head = 0
        while head < trace.queue.count {
            try Task.checkCancellation()
            let id = trace.queue[head]
            head += 1
            let connections = library.related(to: id, includeSuggestions: false)
            // An explicitly requested destination can be on the far end of a
            // large hub. Resolve direct evidence before spending the walk budget.
            if let end, id == start, let direct = connections.first(where: { $0.id == end }) {
                _ = trace.visit(end, from: id, kind: direct.kind, reason: direct.reason)
                return trace
            }
            if suggestions, id == start, let end, let root = library.note(start), let destination = library.note(end) {
                let shared = Set(destination.relatedTaskIDs)
                for task in root.relatedTaskIDs where shared.contains(task) {
                    guard let name = taskNames[task] else { continue }
                    _ = trace.visit(end, from: id, kind: .sharedTask, reason: "Shared task “\(name)”", taskID: task)
                    return trace
                }
                let other = Set(destination.tags.map(Self.key))
                if let tag = root.tags.first(where: { !Self.key($0).isEmpty && other.contains(Self.key($0)) }) {
                    _ = trace.visit(end, from: id, kind: .sharedTag, reason: Self.tagReason(tag), tag: tag)
                    return trace
                }
            }
            for edge in connections {
                if trace.visit(edge.id, from: id, kind: edge.kind, reason: edge.reason) { return trace }
            }
            guard suggestions, let note = library.note(id) else { continue }
            for task in note.relatedTaskIDs {
                guard let name = taskNames[task], expandedTasks.insert(task).inserted else { continue }
                for peer in tasks[task] ?? [] {
                    if trace.visit(peer, from: id, kind: .sharedTask, reason: "Shared task “\(name)”", taskID: task) { return trace }
                }
            }
            for tag in note.tags {
                let key = Self.key(tag)
                guard !key.isEmpty, expandedTags.insert(key).inserted else { continue }
                let reason = Self.tagReason(tag)
                for peer in tags[key] ?? [] {
                    if trace.visit(peer, from: id, kind: .sharedTag, reason: reason, tag: tag) { return trace }
                }
            }
        }
        return trace
    }
}
