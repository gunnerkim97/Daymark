import Foundation

/// A small, read-only representation of MemoryService.export. The companion
/// deliberately has no database, workspace defaults or model dependency.
struct SnapshotFact: Codable, Equatable, Sendable {
    struct Entity: Codable, Equatable, Sendable {
        let id, kind, name: String
        let aliases: [String]
    }
    struct Passage: Codable, Equatable, Sendable {
        struct Source: Codable, Hashable, Sendable {
            let kind: String
            let id: UUID
        }
        let source: Source
        let title, revision, location, quote, method, trust: String
        let confidence: Double
        let recordedAt: Date
    }
    struct Origins: Codable, Equatable, Sendable {
        let firsthand, traced, unresolved: Int
    }
    struct Key: Hashable, Sendable {
        let project: UUID?
        let id: String
    }

    let id: String
    let project: UUID?
    let subject, object: Entity
    let predicate, category, trust, method, revision: String
    let negated: Bool
    let confidence: Double
    let updated: Date
    let validFrom, validUntil: Date?
    let supersededBy: String?
    let evidenceCount: Int
    let evidence: [Passage]
    let origins: Origins?

    var key: Key { Key(project: project, id: id) }
    var verb: String { predicate.replacingOccurrences(of: "_", with: " ") }
    var sentence: String { "\(negated ? "Denied claim — " : "")\(subject.name) \(verb) \(object.name)" }
    var searchText: String {
        ([subject.name, object.name, verb, category, trust] + subject.aliases + object.aliases)
            .joined(separator: "\n")
    }

    func validate() -> Bool {
        let states: Set<String> = ["confirmed", "statement", "inference", "proposal", "speculative", "rejected"]
        let methods: Set<String> = ["deterministic", "pattern", "person", "model", "worker"]
        let categories: Set<String> = ["semantic", "episodic", "procedural", "preference", "decision", "negative", "prospective"]
        let types: Set<String> = ["task", "project", "note", "question", "session", "routine", "event", "document",
                                  "person", "concept", "process", "topic", "value", "group", "place", "tool", "choice", "goal"]
        func validID(_ text: String) -> Bool {
            (1...256).contains(text.utf8.count) && text.utf8.allSatisfy { (33...126).contains($0) }
        }
        func isDigest(_ text: String) -> Bool {
            text.utf8.count == 64 && text.utf8.allSatisfy {
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }
        }
        guard validID(id), isDigest(revision), !predicate.isEmpty, predicate.utf8.count <= 400,
              methods.contains(method), categories.contains(category),
              states.contains(trust), (0...1).contains(confidence),
              (1...12).contains(evidence.count), evidenceCount >= evidence.count,
              supersededBy.map(validID) != false else { return false }
        if let origins, min(origins.firsthand, origins.traced, origins.unresolved) < 0 { return false }
        for entity in [subject, object] {
            guard types.contains(entity.kind), !entity.name.isEmpty, validID(entity.id),
                  entity.aliases.count <= 32 else { return false }
        }
        return evidence.allSatisfy {
            states.contains($0.trust) && methods.contains($0.method) && isDigest($0.revision) &&
                validID($0.source.kind) && (0...1).contains($0.confidence)
        }
    }
}

enum ReadIssue: LocalizedError, Equatable {
    case file, large, empty, line(Int), duplicate(Int)
    var errorDescription: String? {
        switch self {
        case .file: "Select a readable .jsonl export from Daymark Memory."
        case .large: "Choose a smaller project. Each file can hold up to 25,000 relationships and 48 MiB."
        case .empty: "This file contains no relationships. Export a project from Memory and try again."
        case .line(let n): "Check line \(n). It could not be read as a Daymark relationship."
        case .duplicate(let n): "A relationship appears twice in this project. Check line \(n) or export again."
        }
    }
}

struct Snapshot: Sendable {
    static let maximumBytes = 48 * 1024 * 1024
    let rows: [SnapshotFact.Key: SnapshotFact]
    let scopes: Set<UUID?>

    init(file: URL) throws {
        guard file.isFileURL, file.pathExtension.lowercased() == "jsonl",
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let bytes = values.fileSize else { throw ReadIssue.file }
        guard bytes <= Self.maximumBytes else { throw ReadIssue.large }
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw ReadIssue.file }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.maximumBytes + 1), data.count == bytes else {
            if bytes == 0 { throw ReadIssue.empty }
            throw ReadIssue.file
        }
        try self.init(bytes: data)
    }

    init(bytes data: Data) throws {
        guard data.count <= Self.maximumBytes else { throw ReadIssue.large }
        var cursor = data.startIndex
        var parsed: [SnapshotFact.Key: SnapshotFact] = [:]
        var found: Set<UUID?> = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        while cursor < data.endIndex {
            try Task.checkCancellation()
            let end = data[cursor...].firstIndex(of: 10) ?? data.endIndex
            let line = parsed.count + 1
            guard line <= 25_000 else { throw ReadIssue.large }
            guard end - cursor <= 1024 * 1024,
                  let fact = try? decoder.decode(SnapshotFact.self, from: data[cursor..<end]),
                  fact.validate() else { throw ReadIssue.line(line) }
            guard parsed.updateValue(fact, forKey: fact.key) == nil else { throw ReadIssue.duplicate(line) }
            found.insert(fact.project)
            cursor = end + 1
        }
        guard !parsed.isEmpty else { throw ReadIssue.empty }
        rows = parsed
        scopes = found
    }
}
