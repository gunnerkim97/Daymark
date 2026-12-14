import Foundation
import DaymarkCore

// Independent of the bare-vector comparison. This measures the full Swift
// adapters, lexical and semantic search, expansion, reranking and assembly.
private struct Pair: Decodable {
    struct Sample: Decodable { let passage, query: String }
    let id, form: String
    let en, ko: Sample
    func text(_ language: String) -> Sample { language == "en" ? en : ko }
}

private struct Metrics {
    var n = 0, first = 0, third = 0, recall = 0, citations = 0, correct = 0
    var estimate = 0, baseline = 0
    var ms = [Double]()
    var misses = [String]()
    mutating func record(_ reply: MemoryBriefing, control: [UUID], target: UUID, label: String, fixtures: [UUID: String]) throws {
        n += 1
        let sources = reply.facts.compactMap { $0.evidence.first?.source.id }
        if sources.first == target { first += 1 } else { misses.append(label) }
        if sources.prefix(3).contains(target) { third += 1 }
        if control.first == target { recall += 1 }
        for fact in reply.facts {
            for item in fact.evidence {
                citations += 1
                if fixtures[item.source.id]?.contains(item.quote) == true { correct += 1 }
            }
        }
        estimate += reply.receipt.estimatedTokens
        baseline += reply.receipt.baselineTokens
        ms.append(reply.receipt.milliseconds)
        guard reply.receipt.estimatedTokens <= reply.receipt.budget else { throw DaymarkError("Context limit failed") }
    }
    func printResult(_ name: String) {
        guard !ms.isEmpty else { return }
        let timings = ms.sorted()
        print(name, "n", n, "top1", first, "top3", third, "legacy1", recall, "quotes", correct, "/", citations,
              "tokens", estimate, "/", baseline, "p50", String(format: "%.2f", timings[n / 2]),
              "p95", String(format: "%.2f", timings[min(n - 1, Int(0.95 * Double(n)))]))
        if !misses.isEmpty { print("Missed first", misses.joined(separator: ", ")) }
    }
}

@main struct BriefingStudy {
    static func main() async throws {
        let env = ProcessInfo.processInfo.environment
        let fixture = env["DAYMARK_E5_FIXTURE"] ?? "scripts/embeddings/relevance.json"
        let contents = try Data(contentsOf: URL(fileURLWithPath: fixture))
        let pairs = try JSONDecoder().decode([Pair].self, from: contents)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for language in ["en", "ko"] {
            let db = try Database(url: folder.appendingPathComponent(language + ".sqlite"))
            let service = MemoryService(database: db)
            var policy = MemoryPolicy()
            policy.providers = [.library]
            policy.enabled = true
            policy.embedding = .init(provider: language == "ko" ? .appleKorean : .appleEnglish)
            if let port = env["DAYMARK_E5_PORT"], let number = UInt16(port) {
                policy.embedding = .init(provider: .server, service: env["DAYMARK_TEST_QWEN"] == "1" ? .qwen3 : .multilingualE5)
                policy.embedding.service.endpoint = "http://127.0.0.1:\(number)/v1"
                policy.indexOnLoopback = true
            }
            try service.configure(policy)
            var notes = [Note]()
            for (i, pair) in pairs.enumerated() {
                var note = Note(title: "N\(i + 1)", body: pair.text(language).passage)
                note.id = UUID(uuidString: "DA000000-0000-4000-8000-" + String(format: "%012d", i + 1))!
                note.createdAt = Date(timeIntervalSince1970: 1_797_000_000)
                note.updatedAt = note.createdAt
                try db.save(note)
                notes.append(note)
            }
            let fixtures = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0.body) })
            let then = ProcessInfo.processInfo.systemUptime
            let report = try service.synchronize()
            let vectors = try await service.embedLocally(batches: 200)
            print("Indexed", language, policy.embedding.displayName, report.changedFacts, "facts,", vectors?.newVectors ?? 0,
                  "model inputs in", ProcessInfo.processInfo.systemUptime - then, "seconds")
            for source in (policy.embedding.usesNetwork ? ["en", "ko"] : [language]) {
                var groups = [String: Metrics]()
                for (i, pair) in pairs.enumerated() {
                    let text = pair.text(source).query
                    let control = try RecallSearch.find(text, notes: notes).items.map { $0.citation.noteID }
                    let response = try await service.retrieve(MemoryRequest(text, budget: .compact, limit: 3))
                    if let fallback = response.receipt.fallback { print("Fallback", fallback) }
                    let restored = try service.explain(response.receipt.id)
                    guard restored.context == response.context else { throw DaymarkError("Receipt content changed.") }
                    try groups[pair.form, default: Metrics()].record(response, control: control, target: notes[i].id, label: pair.id, fixtures: fixtures)
                }
                for key in groups.keys.sorted() { groups[key]?.printResult(source + " to " + language + " " + key) }
            }
        }
    }
}
