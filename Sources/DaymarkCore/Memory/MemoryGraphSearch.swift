import Foundation
import Darwin
import SQLite3

public struct MemoryGraphSearch: Sendable {
    public enum Status: Sendable { case needsSetup, unavailable, ready }
    public struct Result: Sendable {
        public let hit: WorkspaceSearch.Hit
        public let detail: String
    }
    public let status: Status
    public let results: [Result]
    public let version: Int64
    public let nextTransition: Date?
}

extension MemoryService {
    /// Quick search must never refresh Memory, record a retrieval or request
    /// an embedding. Read only a complete, current desktop generation.
    public func graphSearch(_ text: String, only kind: WorkspaceSearch.Kind? = nil, limit: Int = 4,
                            disabledModules: Set<String> = []) throws -> MemoryGraphSearch {
        try requireDesktop()
        try Task.checkCancellation()
        let version = database.version
        func empty(_ status: MemoryGraphSearch.Status) -> MemoryGraphSearch {
            MemoryGraphSearch(status: status, results: [], version: version, nextTransition: nil)
        }
        guard !disabledModules.contains("memory") else { return empty(.needsSetup) }
        do {
            guard let scope = try database.memoryRead({ try? MemoryScope(database, access: .desktop) }),
                  !scope.providers.isDisjoint(with: [.tasks, .projects, .library, .decisions, .meetings, .research, .routines])
            else { return empty(.needsSetup) }
            // A toggle can reach the UI before the saved switches or index.
            guard scope.providers.allSatisfy({ !disabledModules.contains($0.requiredModule) }) else {
                return empty(.unavailable)
            }
            let catalog = try SearchCatalog(workspace: database)
            let state = try catalog.checkpoint()
            guard state.terms == MemoryCatalog.lexicalVersion, state.totals == MemoryCatalog.totalsVersion,
                  state.tagScreen == MemoryCatalog.tagScreenVersion, state.nextChange.map({ $0 > Date() }) ?? true,
                  try database.memoryRead({ try MemoryScan(database, scope) }) == state.scan,
                  try catalog.readIndex({ try $0.stats().generation }) == state.generation else { return empty(.unavailable) }
            try Task.checkCancellation()
            var search = GraphLookup(database: database, catalog: catalog, scope: scope)
            let results = try search.connected(text, only: kind, limit: min(limit, 35))
            try Task.checkCancellation()
            guard try catalog.readIndex({ try $0.stats().generation }) == state.generation else { return empty(.unavailable) }
            try authorize(state.scan)
            guard version == database.version, state.nextChange.map({ $0 > Date() }) ?? true else {
                return empty(.unavailable)
            }
            return MemoryGraphSearch(status: .ready, results: results, version: version, nextTransition: state.nextChange)
        } catch {
            try Task.checkCancellation()
            return empty(.unavailable)
        }
    }
}

/// Opening MemoryCatalog also creates or migrates its schema. Use SQLite's
/// read-only mode here, with one snapshot and no wait for a busy catalog.
private final class SearchCatalog {
    private let index: RustIndex
    private let handle: OpaquePointer

    init(workspace: Database) throws {
        let root = MemoryCatalog.directory(workspace)
        let directory = root.appendingPathComponent("index", isDirectory: true)
        let files = FileManager.default
        guard try files.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType == .typeDirectory,
              try files.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory,
              let absolute = realpath(root.path, nil) else { throw MemoryRetry.changed }
        defer { free(absolute) }
        // NOFOLLOW checks every component. macOS temporary directories may
        // use /var even when the URL has been standardized by Foundation.
        let path = String(cString: absolute) + "/catalog.sqlite"
        var connection: OpaquePointer?
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let connection, sqlite3_exec(connection, "PRAGMA trusted_schema=OFF; BEGIN", nil, nil, nil) == SQLITE_OK else {
            if let connection { sqlite3_close_v2(connection) }
            throw MemoryRetry.changed
        }
        handle = connection
        index = RustIndex(directory: directory)
    }

    deinit { sqlite3_close_v2(handle) }

    /// Rust normally waits for a writer for up to twelve seconds. Skip a busy
    /// generation immediately. Never hold its lock across a workspace read.
    func readIndex<T>(_ body: (RustIndex) throws -> T) throws -> T {
        try Task.checkCancellation()
        let path = index.directory.appendingPathComponent("daymark-v1.lock").path
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw MemoryRetry.changed }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              flock(fd, LOCK_SH | LOCK_NB) == 0 else { throw MemoryRetry.changed }
        let result = try body(index)
        try Task.checkCancellation()
        return result
    }

    private func read<T>(_ sql: String, _ args: [String] = [], _ row: (OpaquePointer) throws -> T) throws -> [T] {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else {
            throw MemoryRetry.changed
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in args.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK else {
                throw MemoryRetry.changed
            }
        }
        var rows = [T]()
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append(try row(statement))
            case SQLITE_DONE: return rows
            default: throw MemoryRetry.changed
            }
        }
    }

    func checkpoint() throws -> MemoryCatalog.State {
        let states = try read("SELECT body FROM checkpoint WHERE id=1") {
            try JSONDecoder().decode(MemoryCatalog.State.self, from: memoryData($0))
        }
        guard let state = states.first else { throw MemoryRetry.changed }
        return state
    }

    func revision(_ key: MemorySourceKey) throws -> String? {
        try read("SELECT revision FROM catalog WHERE origin=? AND occurrences>0", [key.key]) { memoryText($0) }.first
    }

    func facts(_ hits: [MemoryHit]) throws -> [MemoryFact] {
        guard !hits.isEmpty else { return [] }
        let marks = hits.map { _ in "?" }.joined(separator: ",")
        let sql = "SELECT body FROM facts WHERE active=1 AND id IN (\(marks))"
        let decoder = JSONDecoder()
        let rows = try read(sql, hits.map(\.id)) { try decoder.decode(MemoryFact.self, from: memoryData($0)) }
        let facts = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return hits.compactMap { facts[$0.id] }.filter {
            $0.active(at: Date()) && !$0.negated && $0.trust.established && $0.method == .deterministic
                && $0.evidenceCount == 1 && $0.evidence.first?.method == .deterministic
        }
    }
}

private struct GraphLookup {
    let database: Database
    let catalog: SearchCatalog
    let scope: MemoryScope
    var records = [MemorySourceKey: WorkspaceSearch.Hit]()

    /// Use only IDs from structured record links. Equal titles, similar
    /// passages, model proposals and shared status values are never links.
    private struct Link {
        let kind: String
        let forward: String
        let reverse: String
    }
    private static let links: [String: Link] = [
        "belongs_to": Link(kind: Project.kind, forward: "Belongs to", reverse: "Project for"),
        "depends_on": Link(kind: WorkItem.kind, forward: "Depends on", reverse: "Required by"),
        "concerns": Link(kind: WorkItem.kind, forward: "About", reverse: "Task for"),
        "links_to": Link(kind: Note.kind, forward: "Links to", reverse: "Linked from"),
        "answered_by": Link(kind: Note.kind, forward: "Answered by", reverse: "Answers"),
        "investigates": Link(kind: Note.kind, forward: "Investigates", reverse: "Source for"),
        "replaces": Link(kind: Note.kind, forward: "Replaces", reverse: "Replaced by")
    ]

    /// The checkpoint already covers all transitive permissions, exclusions,
    /// tags and ownership rules. Verify both endpoints still have the exact
    /// projected bytes and construct the destination from the live record.
    private mutating func record(_ key: MemorySourceKey, entity: MemoryEntity) throws -> WorkspaceSearch.Hit? {
        guard [.task, .note, .project, .question, .routine].contains(entity.kind),
              scope.sourceKinds.contains(key.kind), !scope.policy.exclusions.contains(key),
              MemoryEntity.record(entity.kind, "", key.id).id == entity.id else { return nil }
        if let known = records[key] { return known }
        guard let revision = try catalog.revision(key), let raw = try database.memoryRow(key),
              MemoryKey.digest(raw.data) == revision else { return nil }
        let title: String, kind: WorkspaceSearch.Kind
        var project: UUID?, day: Date?, done = false
        switch (key.kind, entity.kind) {
        case (WorkItem.kind, .task):
            let task = try raw.decode(WorkItem.self)
            title = task.title
            kind = .task
            project = task.projectID
            day = task.day
            done = task.isDone
        case (Note.kind, .note):
            title = try raw.decode(Note.self).title
            kind = .note
        case (Project.kind, .project):
            let item = try raw.decode(Project.self)
            guard !item.archived else { return nil }
            title = item.name
            kind = .project
        case (ResearchQuestion.kind, .question):
            title = try raw.decode(ResearchQuestion.self).title
            kind = .question
        case (Routine.kind, .routine):
            title = try raw.decode(Routine.self).title
            kind = .routine
        default: return nil
        }
        let hit = WorkspaceSearch.Hit(kind: kind, id: key.id, title: String(title.prefix(240)), detail: nil, tag: nil,
                                      projectID: project, day: CivilDay(wrappedValue: day), done: done)
        records[key] = hit
        return hit
    }

    private mutating func target(_ fact: MemoryFact) throws -> WorkspaceSearch.Hit? {
        guard let link = Self.links[fact.predicate.rawValue], let quote = fact.evidence.first?.quote,
              let id = UUID(uuidString: quote) else { return nil }
        return try record(MemorySourceKey(kind: link.kind, id: id), entity: fact.object)
    }

    mutating func connected(_ text: String, only kind: WorkspaceSearch.Kind?, limit: Int) throws -> [MemoryGraphSearch.Result] {
        let tokens = WorkspaceSearch.tokens(text).map(WorkspaceSearchToken.init)
        guard !tokens.isEmpty, tokens.allSatisfy({ !$0.text.isEmpty }), text.utf8.count <= 4096, limit > 0 else { return [] }
        func matches(_ title: String, extra: String = "", tag: Bool = false) -> Bool {
            tokens.allSatisfy { token in
                (!token.tag && token.match(title) != nil) || ((!token.tag || tag) && token.match(extra) != nil)
            }
        }
        // Rust's lexical candidates can include individually approved diary
        // or agent content. Only a match in a visible record may seed a walk.
        let hits = try catalog.readIndex { try $0.search(text, hops: 0, limit: 80) }
        var seeds = [String: Int]()
        for fact in try catalog.facts(hits) {
            try Task.checkCancellation()
            guard let proof = fact.evidence.first,
                  let item = try record(proof.source, entity: fact.subject) else { continue }
            let field = ["records", "tagged", "has_step"].contains(fact.predicate.rawValue) ? proof.quote : ""
            if matches(item.title, extra: field, tag: fact.predicate.rawValue == "tagged"), seeds[fact.subject.id] == nil {
                seeds[fact.subject.id] = seeds.count
            }
            if let item = try target(fact), matches(item.title), seeds[fact.object.id] == nil {
                seeds[fact.object.id] = seeds.count
            }
        }
        guard !seeds.isEmpty else { return [] }
        try Task.checkCancellation()
        let neighbors = try catalog.readIndex { try $0.search("", seeds: seeds.keys.sorted(), hops: 1, limit: max(80, limit * 8)) }
        let edges = try catalog.facts(neighbors).filter { Self.links[$0.predicate.rawValue] != nil }
        func rank(_ fact: MemoryFact) -> Int {
            let a = seeds[fact.subject.id], b = seeds[fact.object.id]
            return min(a ?? .max, b ?? .max) + (a != nil && b != nil ? seeds.count : 0)
        }
        var results = [MemoryGraphSearch.Result]()
        var seen = Set<String>()
        for fact in edges.sorted(by: { rank($0) < rank($1) }) {
            try Task.checkCancellation()
            guard fact.subject.id != fact.object.id,
                  let link = Self.links[fact.predicate.rawValue], let proof = fact.evidence.first,
                  let source = try record(proof.source, entity: fact.subject), let target = try target(fact) else { continue }
            // The graph-only view can show a link between two literal matches.
            // Prefer new, nonliteral destinations in the combined view.
            if seeds[fact.subject.id] != nil, kind == nil || kind == target.kind, seen.insert(fact.object.id).inserted {
                results.append(.init(hit: target, detail: link.reverse + " " + source.title))
                if results.count == limit { break }
            }
            if seeds[fact.object.id] != nil, kind == nil || kind == source.kind, seen.insert(fact.subject.id).inserted {
                results.append(.init(hit: source, detail: link.forward + " " + target.title))
                if results.count == limit { break }
            }
        }
        return results
    }
}
