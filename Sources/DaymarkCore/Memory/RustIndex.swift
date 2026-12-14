import Darwin
import Foundation

/// Wire v1 carries **authorized projections** only. No request from a model
/// gets to select a storage directory, open a library, or pass raw JSON here.
struct RustFact: Codable, Sendable {
    let id: String
    let subject: String
    let predicate: String
    let object: String
    let text: String
    let project: String
    var vectors: [[Float]]
    var objectIsValue = false
    private enum CodingKeys: String, CodingKey {
        case id, subject, predicate, object, text, project, vectors
        case objectIsValue = "object_is_value"
    }
}

public struct MemoryIndexMetrics: Codable, Sendable, Equatable {
    public let nodes, edges, vectors, bytes: Int
    public let generation: UInt64
    public let dimensions, segments: Int?
    public let journalBytes: Int?
}

public struct MemoryHit: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let score, lexical, semantic, graph: Double
    public let hops: Int
}

enum MemoryEngineFault: LocalizedError {
    case unavailable, mismatched, interrupted
    case rejected(String)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "The Rust memory library is unavailable. Rebuild Daymark with its memory engine or use the complete app bundle."
        case .mismatched: return "This version of the memory library needs a matching Daymark build."
        case .interrupted: return "The memory index returned an incomplete result. Try rebuilding the index."
        case .rejected(let reason): return reason
        }
    }
}

/// Load the packaged binary relative to the executable. Only a debug build
/// can use a test override. Keep it loaded for the process lifetime, including
/// while another thread calls into Rust.
private final class MemoryLibrary: @unchecked Sendable {
    typealias Call = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
    typealias Release = @convention(c) (UnsafeMutablePointer<CChar>) -> Void
    typealias Version = @convention(c) () -> UInt32
    private let call: Call
    private let release: Release
    static let shared: Result<MemoryLibrary, Error> = Result { try MemoryLibrary() }

    private init() throws {
        let name = "libdaymark_memory.dylib"
        guard let executable = Bundle.main.executableURL else { throw MemoryEngineFault.unavailable }
        let bin = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        var paths = [bin.deletingLastPathComponent().appendingPathComponent("Frameworks").appendingPathComponent(name)]
        #if DEBUG
        paths.append(bin.appendingPathComponent(name))
        if let override = ProcessInfo.processInfo.environment["DAYMARK_TEST_MEMORY_LIBRARY"], override.hasPrefix("/") {
            paths = [URL(fileURLWithPath: override)]
        }
        #endif
        guard let library = paths.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let handle = dlopen(library.path, RTLD_NOW | RTLD_LOCAL) else { throw MemoryEngineFault.unavailable }
        guard let v = dlsym(handle, "dm_memory_version"),
              unsafeBitCast(v, to: Version.self)() == 1,
              let c = dlsym(handle, "dm_memory_call"), let f = dlsym(handle, "dm_memory_free") else {
            dlclose(handle)
            throw MemoryEngineFault.mismatched
        }
        self.call = unsafeBitCast(c, to: Call.self)
        self.release = unsafeBitCast(f, to: Release.self)
    }

    func exchange(_ bytes: Data) throws -> Data {
        let input = String(decoding: bytes, as: UTF8.self)
        guard let response = input.withCString({ call($0) }) else { throw MemoryEngineFault.interrupted }
        defer { release(response) }
        let result = Data(bytes: response, count: strlen(response))
        struct Status: Decodable { let ok: Bool; let error: String? }
        guard let status = try? JSONDecoder().decode(Status.self, from: result) else { throw MemoryEngineFault.interrupted }
        guard status.ok else { throw MemoryEngineFault.rejected(status.error ?? "The memory engine rejected the request.") }
        return result
    }
}

struct RustIndex: Sendable {
    let directory: URL
    private struct Request: Encodable {
        let op: String
        let root: String
        var upsert: [RustFact]?
        var remove: [String]?
        var query: String?
        var vector: [Float]?
        var seeds: [String]?
        var project: String?
        var hops: Int?
        var limit: Int?
        var id: String?
        var start: String?
        var end: String?
        var fields: [RustMapField]?
        var toward: RustMapField?
        var away: RustMapField?
        var forward_only: Bool?
        var exclude: [String]?
    }

    private func send<T: Decodable>(_ request: Request, _ type: T.Type) throws -> T {
        let result = try MemoryLibrary.shared.get().exchange(JSONEncoder().encode(request))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let response = try? decoder.decode(T.self, from: result) else { throw MemoryEngineFault.interrupted }
        return response
    }

    private struct Empty: Decodable {}
    private struct Matches: Decodable { let hits: [MemoryHit] }
    private struct Path: Decodable { let path: [String] }
    func stats() throws -> MemoryIndexMetrics {
        try send(Request(op: "stats", root: directory.path), MemoryIndexMetrics.self)
    }
    func compact() throws { _ = try send(Request(op: "compact", root: directory.path), Empty.self) }
    func reset() throws { _ = try send(Request(op: "reset", root: directory.path), Empty.self) }
    func apply(upsert: [RustFact] = [], remove: [String] = []) throws {
        if !upsert.isEmpty || !remove.isEmpty {
            _ = try send(Request(op: "apply", root: directory.path, upsert: upsert, remove: remove), Empty.self)
        }
    }
    func search(_ query: String, embedding: [Float]? = nil, seeds: [String] = [], project: String? = nil,
                hops: Int = 2, limit: Int = 40) throws -> [MemoryHit] {
        try send(Request(op: "search", root: directory.path, query: query, vector: embedding,
                         seeds: seeds, project: project, hops: hops, limit: limit), Matches.self).hits
    }
    func project(_ fields: [RustMapField], project: String?) throws -> RustMapResult {
        try send(Request(op: "project", root: directory.path, project: project, fields: fields), RustMapResult.self)
    }
    func examples(toward: RustMapField, away: RustMapField, project: String?) throws -> RustExampleList {
        try send(Request(op: "examples", root: directory.path, project: project, toward: toward, away: away),
                 RustExampleList.self)
    }
    func neighbors(_ id: String, project: String? = nil, limit: Int = 20) throws -> [MemoryHit] {
        try send(Request(op: "neighbors", root: directory.path, project: project, limit: limit, id: id), Matches.self).hits
    }
    func path(_ start: String, _ end: String, project: String? = nil, hops: Int = 8,
              forward: Bool = false, excluding skip: Set<String> = []) throws -> [String] {
        try send(Request(op: "path", root: directory.path, project: project, hops: hops, start: start, end: end,
                         forward_only: forward ? true : nil, exclude: skip.isEmpty ? nil : skip.sorted()), Path.self).path
    }
}
