// Swift-to-Rust measurements. All documents are synthetic. Every semantic
// vector comes from the installed English NaturalLanguage sentence model.
import Accelerate
import DaymarkCore
import Foundation
import NaturalLanguage

struct SampleEdge: Encodable {
    let id: String
    let subject: String
    let predicate: String
    let object: String
    let text: String
    let vectors: [[Float]]
}

struct Input: Encodable {
    let root: String
    let op: String
    var upsert: [SampleEdge]?
    var query: String?
    var vector: [Float]?
    var hops: Int?
    var limit: Int?
    var start: String?
    var end: String?
    var remove: [String]?
    var id: String?
}

struct Reply: Decodable {
    let ok: Bool
    let error: String?
    struct Hit: Decodable {
        let id: String
        let semantic: Double
        let lexical: Double
        let graph: Double
    }
    let hits: [Hit]?
    let path: [String]?
    let nodes: Int?
    let edges: Int?
    let vectors: Int?
    let bytes: Int?
}

struct Engine {
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("daymark-ann-\(UUID())")
    let model: NLEmbedding

    init() throws {
        guard dm_memory_version() == 1,
              let installed = NLEmbedding.sentenceEmbedding(for: .english) else {
            throw DaymarkError("The installed English sentence model and ABI v1 are required.")
        }
        model = installed
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    func vector(_ text: String) throws -> [Float] {
        guard let value = model.vector(for: text), value.count == model.dimension else {
            throw DaymarkError("The sentence model did not return a complete vector.")
        }
        let length = sqrt(value.reduce(0.0) { $0 + $1 * $1 })
        guard length.isFinite, length > 0 else { throw DaymarkError("Expected a finite vector.") }
        return value.map { Float($0 / length) }
    }

    @discardableResult
    func call(_ op: String, rows: [SampleEdge]? = nil, query: String? = nil,
              vector: [Float]? = nil, hops: Int? = nil, limit: Int? = nil,
              start: String? = nil, end: String? = nil, remove: [String]? = nil,
              id: String? = nil) throws -> Reply {
        let input = Input(root: scratch.path, op: op, upsert: rows, query: query,
                          vector: vector, hops: hops, limit: limit, start: start, end: end,
                          remove: remove, id: id)
        let message = try JSONEncoder().encode(input)
        let request = String(decoding: message, as: UTF8.self)
        let reply: Reply = try request.withCString { cString in
            guard let p = dm_memory_call(cString) else { throw DaymarkError("The engine did not reply.") }
            defer { dm_memory_free(p) }
            return try JSONDecoder().decode(Reply.self, from: Data(String(cString: p).utf8))
        }
        guard reply.ok else { throw DaymarkError(reply.error ?? "Engine error") }
        return reply
    }
}

func timing(_ times: [Double]) -> [String: Double] {
    let sorted = times.sorted()
    return ["p50_ms": sorted[(sorted.count-1)/2], "p95_ms": sorted[Int(ceil(Double(sorted.count)*0.95))-1]]
}

private func milliseconds(_ start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0
}

struct Corpus {
    static let roles = [
        "curator", "finance coordinator", "researcher", "exhibition planner", "studio director",
        "editor", "interpreter", "account manager", "organizer", "architect",
        "operations lead", "archivist", "librarian", "project owner", "test engineer", "photographer"
    ]
    static let actions = [
        "approved", "rejected", "reviewed", "rewrote", "asked about",
        "posted", "archived", "sent", "deleted", "signed",
        "requested", "updated", "proofread", "verified", "annotated",
        "designed", "flagged a mistake in", "forgot to attach", "duplicated", "recovered",
        "translated", "shared", "printed", "compared two versions of", "circulated"
    ]
    static let subjects = [
        "floor plan", "rider", "invoice", "contract", "tentative schedule",
        "access policy", "meeting agenda", "working budget", "team roster", "color proof",
        "city permit", "scientific abstract", "welcome letter", "reading list", "commission report",
        "project charter", "product brief", "diagram", "interview transcript", "grant proposal",
        "first chapter", "image caption", "list of risks", "maintenance checklist", "technical memo"
    ]
    static let times = [
        "before the next committee meeting", "after the last train", "at the exhibition hall",
        "in July", "for the upcoming residency", "at the client’s request", "during an audit",
        "after a question from the team", "just before printing", "on Monday",
        "before the year ended", "for the studio", "in an evening session"
    ]
    static func lines(_ i: Int) -> (String, String) {
        let role = roles[(i/625)%16], action = actions[(i/25)%25], subject = subjects[i%25]
        let base = i % 10_000
        let time = times[(base * 7 + base/7 + i/10_000) % times.count]
        return ("The \(role) \(action) the \(subject) \(time).",
                "Find material about the \(subject) and the \(role) \(time).")
    }
}

func evaluateANN(_ engine: Engine, count n: Int) throws -> [String: Any] {
    guard (1024...100_000).contains(n) else { throw DaymarkError("Choose 1024–100000 records.") }
    var matrix = [[Float]]()
    var group = [SampleEdge]()
    var encodingMS = 0.0, ingestMS = 0.0
    for i in 0..<n {
        try autoreleasepool {
            let body = Corpus.lines(i).0
            let start = DispatchTime.now().uptimeNanoseconds
            let v = try engine.vector(body)
            encodingMS += milliseconds(start)
            matrix.append(v)
            group.append(SampleEdge(id: "e\(i)", subject: "owner\(i/625)", predicate: "recorded",
                                    object: "work\(i)", text: body, vectors: [v]))
            if group.count == 256 || i + 1 == n {
                let io = DispatchTime.now().uptimeNanoseconds
                try engine.call("apply", rows: group)
                ingestMS += milliseconds(io)
                group.removeAll(keepingCapacity: true)
            }
        }
    }
    let compact = DispatchTime.now().uptimeNanoseconds
    try engine.call("compact")
    let compactMS = milliseconds(compact)
    let stats = try engine.call("stats")
    guard stats.vectors == n, stats.edges == n else { throw DaymarkError("Unexpected vector count.") }
    var recall1 = 0, recall10 = 0, selfTop = 0, exactTimes = [Double](), annTimes = [Double]()
    var encoding = [Double]()
    let sampleCount = 64
    for j in 0..<sampleCount {
        let i = (j * 1397 + 31) % n
        let start = DispatchTime.now().uptimeNanoseconds
        let q = try engine.vector(Corpus.lines(i).1)
        encoding.append(milliseconds(start))
        let linear = DispatchTime.now().uptimeNanoseconds
        let scores = matrix.enumerated().map { (index: $0.offset, dot: vDSP.dot($0.element, q)) }
        let expected = scores.sorted { $0.dot > $1.dot }.prefix(10).map(\.index)
        exactTimes.append(milliseconds(linear))
        let indexed = DispatchTime.now().uptimeNanoseconds
        let found = try engine.call("search", vector: q, hops: 0, limit: 10).hits ?? []
        annTimes.append(milliseconds(indexed))
        let unique = Set(found.map(\.id))
        guard found.count == 10, unique.count == 10 else { throw DaymarkError("Incomplete results.") }
        for hit in found {
            guard let k = Int(hit.id.dropFirst()), abs(Double(scores[k].dot) - hit.semantic) < 0.00001 else {
                throw DaymarkError("A returned cosine failed independent verification.")
            }
        }
        if found.first?.id == "e\(expected[0])" { recall1 += 1 }
        recall10 += unique.intersection(expected.map { "e\($0)" }).count
        let same = try engine.call("search", vector: matrix[i], hops: 0, limit: 1).hits?.first
        if same?.id == "e\(i)" { selfTop += 1 }
    }
    return ["count": n, "encoding_s": encodingMS / 1000, "apply_s": ingestMS / 1000,
            "compact_s": compactMS / 1000, "bytes": stats.bytes!, "queries": sampleCount,
            "ann_with_ffi": timing(annTimes), "swift_full_dot_sort": timing(exactTimes),
            "query_encoding": timing(encoding), "top_one_matches": recall1,
            "recall_at_10": Double(recall10) / Double(sampleCount*10), "self_first": selfTop]
}

@main struct Benchmark {
    static func main() throws {
        let engine = try Engine()
        defer { try? FileManager.default.removeItem(at: engine.scratch) }
        var report: [String: Any]
        let arg = CommandLine.arguments.dropFirst().first ?? "10000"
        if arg == "encode" || arg == "backfill" || arg == "large" {
            let count = Int(CommandLine.arguments.dropFirst(2).first ?? "") ?? 0
            report = try largeStudy(engine, count: count, encodeOnly: arg != "large", fromEnd: arg == "backfill")
        } else if arg == "quality" || arg == "development" {
            report = try evaluateQuality(engine, useHoldout: arg == "quality")
        } else if arg == "fields" {
            report = try evaluateFields(engine)
        } else if arg == "associations" || arg == "unshared" {
            report = try evaluateConnections(engine, privateReviewers: arg == "unshared")
        } else {
            report = try evaluateANN(engine, count: Int(arg) ?? 10000)
        }
        if arg != "associations" && arg != "unshared" {
            report["model"] = "NLEmbedding.sentenceEmbedding(english)"
            report["dimension"] = engine.model.dimension
            report["revision"] = engine.model.revision
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        report["process_peak_rss_mib"] = Double(usage.ru_maxrss) / 1_048_576
        print(String(decoding: try JSONSerialization.data(withJSONObject: report,
                   options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
    }
}
