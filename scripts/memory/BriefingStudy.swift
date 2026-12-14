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
    var estimate = 0, baseline = 0, returned = 0, legacyThird = 0, semantic = 0
    var ms = [Double]()
    var misses = [String]()
    mutating func record(_ reply: MemoryBriefing, control: [UUID], target: UUID, label: String, fixtures: [UUID: String]) throws {
        n += 1
        let sources = reply.facts.compactMap { $0.evidence.first?.source.id }
        if sources.first == target { first += 1 } else { misses.append(label) }
        if sources.prefix(3).contains(target) { third += 1 }
        if control.first == target { recall += 1 }
        if control.prefix(3).contains(target) { legacyThird += 1 }
        returned += min(3, sources.count)
        if reply.receipt.model != nil { semantic += 1 }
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
        print(name, "n", n, "top1", first, "top3", third, "legacy1", recall, "legacy3", legacyThird, "returned", returned, "vectorQueries", semantic, "quotes", correct, "/", citations,
              "tokens", estimate, "/", baseline, "p50", String(format: "%.2f", timings[n / 2]),
              "p95", String(format: "%.2f", timings[min(n - 1, Int(0.95 * Double(n)))]))
        if !misses.isEmpty { print("Missed first", misses.joined(separator: ", ")) }
    }
}

@main struct BriefingStudy {
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 4, let port = UInt16(arguments[1]),
              ["text", "apple", "quality", "llama", "local"].contains(arguments[3]),
              (port == 0) == ["text", "apple", "local"].contains(arguments[3]) else {
            throw DaymarkError("Use scripts/memory/study.sh to select an isolated fixture and encoder.")
        }
        let fixture = arguments[2], mode = arguments[3]
        if mode == "local" {
            let env = ProcessInfo.processInfo.environment
            guard let raw = env["DAYMARK_MODEL_STUDY_FILE"], let temporary = env["DAYMARK_MODEL_STUDY_ROOT"],
                  let binary = Bundle.main.executableURL else { throw DaymarkError("Missing isolated model setup.") }
            let root = URL(fileURLWithPath: temporary, isDirectory: true).resolvingSymlinksInPath()
            let expected = root.appendingPathComponent("home/Library/Application Support/Daymark/Models", isDirectory: true)
            guard root.lastPathComponent.hasPrefix("memory-study."),
                  binary.resolvingSymlinksInPath().path.hasPrefix(root.path + "/Study.app/Contents/MacOS/"),
                  expected.path == LocalQwen.modelFolder.resolvingSymlinksInPath().path,
                  LocalQwen.status == .notInstalled else {
                throw DaymarkError("Refusing to install outside an empty, isolated model study.")
            }
            let source = URL(fileURLWithPath: raw).resolvingSymlinksInPath()
            try await LocalQwen.install(from: source, progress: { _ in })
        }
        var overall = Metrics()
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
            if mode == "text" { policy.embedding = .init(provider: .off) }
            if mode == "local" { policy.embedding = .init(provider: .localQwen) }
            if port != 0 {
                policy.embedding = .init(provider: .server, service: mode == "llama" ? .qwen3 : .multilingualE5)
                policy.embedding.service.endpoint = "http://127.0.0.1:\(port)/v1"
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
            for source in (mode == "apple" ? [language] : ["en", "ko"]) {
                var groups = [String: Metrics]()
                for (i, pair) in pairs.enumerated() {
                    let text = pair.text(source).query
                    let control = try RecallSearch.find(text, notes: notes).items.map { $0.citation.noteID }
                    let response = try await service.retrieve(MemoryRequest(text, budget: .compact, limit: 3))
                    if let fallback = response.receipt.fallback { print("Fallback", fallback) }
                    let restored = try service.explain(response.receipt.id)
                    guard restored.context == response.context else { throw DaymarkError("Receipt content changed.") }
                    try overall.record(response, control: control, target: notes[i].id, label: source + "-" + language + "-" + pair.id, fixtures: fixtures)
                    try groups[pair.form, default: Metrics()].record(response, control: control, target: notes[i].id, label: pair.id, fixtures: fixtures)
                }
                for key in groups.keys.sorted() { groups[key]?.printResult(source + " to " + language + " " + key) }
            }
        }
        overall.printResult("Overall")
        if mode == "local" { try await LocalQwen.remove() }
        if (port != 0 || mode == "local") && overall.semantic != overall.n {
            throw DaymarkError("The named server did not encode all study queries. Do not report this as a semantic score.")
        }
    }
}
