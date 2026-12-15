import Foundation
import Darwin
import SQLite3

public struct MemoryGraphSearch: Sendable {
    public enum Status: Sendable, Error {
        case needsSetup, unavailable, ready
        case localModelRequired, vectorsPending, unsupportedLanguage, modelUnavailable, tooLong, unsupportedKind
    }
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
    /// The default palette stays strictly lexical and graph-only.
    public func graphSearch(_ text: String, only kind: WorkspaceSearch.Kind? = nil, limit: Int = 4,
                            disabledModules: Set<String> = []) throws -> MemoryGraphSearch {
        try requireDesktop()
        let version = database.version
        do {
            return try withSearchIndex(version: version, disabled: disabledModules) { search, state, _ in
                let results = try search.connected(text, only: kind, limit: min(limit, 35))
                return MemoryGraphSearch(status: .ready, results: results, version: version, nextTransition: state.nextChange)
            }
        } catch {
            try Task.checkCancellation()
            return MemoryGraphSearch(status: error as? MemoryGraphSearch.Status ?? .unavailable,
                                     results: [], version: version, nextTransition: nil)
        }
    }

    /// Meaning is an explicit, local-only mode. Even an approved loopback
    /// server must never receive text from a live search field.
    public func meaningSearch(_ text: String, only kind: WorkspaceSearch.Kind? = nil, limit: Int = 12,
                              disabledModules: Set<String> = []) async throws -> MemoryGraphSearch {
        try await meaningSearch(text, only: kind, limit: limit, disabledModules: disabledModules) { settings, query in
            guard let result = try await MemoryEmbedder(settings: settings).embed([query], use: .query).first else {
                throw MemoryEmbeddingError.invalidResponse
            }
            return result
        }
    }

    // An injected encoder lets tests cover permission changes during inference
    // without opening an Apple model, Qwen helper, Keychain or server.
    func meaningSearch(_ text: String, only kind: WorkspaceSearch.Kind? = nil, limit: Int = 12,
                       disabledModules: Set<String> = [],
                       encode: @Sendable (MemoryEmbeddingSettings, String) async throws -> [Float]) async throws -> MemoryGraphSearch {
        try requireDesktop()
        try Task.checkCancellation()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = database.version
        typealias Status = MemoryGraphSearch.Status
        func empty(_ status: Status) -> MemoryGraphSearch {
            MemoryGraphSearch(status: status, results: [], version: version, nextTransition: nil)
        }
        guard !query.isEmpty, limit > 0 else { return empty(.ready) }
        guard query.utf8.count <= 1200 else { return empty(.tooLong) }
        if let kind, ![.task, .project, .question, .note, .routine].contains(kind) { return empty(.unsupportedKind) }
        do {
            // Never hold a catalog transaction or Rust file lock during inference.
            let (settings, before) = try withSearchIndex(version: version, disabled: disabledModules) { search, state, stats in
                let settings = search.scope.policy.embedding
                guard settings.enabled, !settings.usesNetwork else { throw Status.localModelRequired }
                guard settings.accepts(query) else { throw Status.unsupportedLanguage }
                guard stats.vectors > 0 else { throw Status.vectorsPending }
                return (settings, state.scan)
            }
            try Task.checkCancellation()
            let vector: [Float]
            do {
                guard let dimension = settings.dimension else { throw MemoryEmbeddingError.missingAssets }
                let values = try await encode(settings, query)
                vector = try MemoryEmbedder.normalized(values, dimension: dimension)
            } catch {
                try Task.checkCancellation()
                return empty(.modelUnavailable)
            }
            try Task.checkCancellation()
            return try withSearchIndex(version: version, disabled: disabledModules) { search, state, stats in
                guard before == state.scan, search.scope.policy.embedding == settings, stats.vectors > 0 else {
                    throw Status.unavailable
                }
                let results = try search.similar(vector: vector, only: kind, limit: min(limit, 35))
                return MemoryGraphSearch(status: .ready, results: results, version: version, nextTransition: state.nextChange)
            }
        } catch {
            try Task.checkCancellation()
            return empty(error as? Status ?? .unavailable)
        }
    }

    /// Searches share the same authorization, live-record and generation checks.
    /// This never creates, synchronizes or migrates the index or logs a receipt.
    private func withSearchIndex<T>(version: Int64, disabled: Set<String>,
        read: (inout GraphLookup, MemoryCatalog.State, MemoryIndexMetrics) throws -> T) throws -> T {
        typealias Status = MemoryGraphSearch.Status
        try Task.checkCancellation()
        guard !disabled.contains("memory") else { throw Status.needsSetup }
        guard version == database.version else { throw Status.unavailable }
        guard let scope = try database.memoryRead({ try? MemoryScope(database, access: .desktop) }),
              !scope.providers.isDisjoint(with: [.tasks, .projects, .library, .decisions, .meetings, .research, .routines])
        else { throw Status.needsSetup }
        guard scope.providers.allSatisfy({ !disabled.contains($0.requiredModule) }) else { throw Status.unavailable }
        let catalog = try SearchCatalog(workspace: database)
        let state = try catalog.checkpoint()
        guard state.terms == MemoryCatalog.lexicalVersion, state.totals == MemoryCatalog.totalsVersion,
              state.tagScreen == MemoryCatalog.tagScreenVersion, state.nextChange.map({ $0 > Date() }) ?? true,
              try database.memoryRead({ try MemoryScan(database, scope) }) == state.scan else { throw Status.unavailable }
        let stats = try catalog.readIndex { try $0.stats() }
        guard stats.generation == state.generation else { throw Status.unavailable }
        var search = GraphLookup(database: database, catalog: catalog, scope: scope)
        let value = try read(&search, state, stats)
        try Task.checkCancellation()
        guard try catalog.readIndex({ try $0.stats().generation }) == state.generation else { throw Status.unavailable }
        try authorize(state.scan)
        guard version == database.version, state.nextChange.map({ $0 > Date() }) ?? true else {
            throw Status.unavailable
        }
        return value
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

    /// Rank records by their own passages, without presenting a similarity as
    /// a saved graph link. Only the single, deterministic cited source may open.
    mutating func similar(vector: [Float], only kind: WorkspaceSearch.Kind?,
                          limit: Int) throws -> [MemoryGraphSearch.Result] {
        // The regular panel already provides exact matches. A keyword
        // match with weak similarity must not outrank the nearest passage.
        let candidates = try catalog.readIndex {
            try $0.search("", embedding: vector, hops: 0, limit: min(240, max(80, limit * 8)))
        }.filter { $0.semantic > 0 }
        var results = [MemoryGraphSearch.Result]()
        var seen = Set<MemorySourceKey>()
        for fact in try catalog.facts(candidates) {
            try Task.checkCancellation()
            guard let proof = fact.evidence.first, !seen.contains(proof.source),
                  let item = try record(proof.source, entity: fact.subject),
                  kind == nil || item.kind == kind else { continue }
            seen.insert(proof.source)
            // Link endpoints may name a hidden project or another source.
            // Use only text authored on the opened record for its preview.
            let field = ["records", "tagged", "has_step"].contains(fact.predicate.rawValue)
            let quote = field ? String(proof.quote.prefix(180)).split(whereSeparator: \.isWhitespace).joined(separator: " ") : ""
            let hint = quote.isEmpty || quote == item.title ? "Similar wording in this record" : quote
            results.append(.init(hit: item, detail: hint))
            if results.count == limit { break }
        }
        return results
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
