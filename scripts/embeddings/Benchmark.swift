import Foundation
import DaymarkCore

private struct Item: Decodable {
    struct Pair: Decodable {
        let passage, query: String
    }
    let id, form: String
    let en, ko: Pair
    func pair(_ language: String) -> Pair { language == "en" ? en : ko }
}

private struct Vectors {
    let passages: [[Float]]
    let queries: [[Float]]
}

private let languages = ["en", "ko"]

private func now() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1e6
}

private func number(_ value: Double) -> String {
    String(format: "%.3f", value)
}

private func percentiles(_ input: [Double]) -> String {
    let ordered = input.sorted()
    func percentile(_ p: Double) -> Double { ordered[Int(ceil(Double(input.count) * p)) - 1] }
    return "p50 \(number(percentile(0.5))) ms, p95 \(number(percentile(0.95))) ms"
}

/// One labeled source per query. A missing result is a miss at all cutoffs.
private func report(_ test: String, _ items: [Item], _ rankings: [[Int]]) {
    let ranks = rankings.enumerated().map { i, row in row.firstIndex(of: i).map { $0 + 1 } ?? Int.max }
    let first = ranks.filter { $0 == 1 }.count
    let top3 = ranks.filter { $0 <= 3 }.count
    let paraphraseFirst = items.indices.filter { items[$0].form == "paraphrase" && ranks[$0] == 1 }.count
    let count = Double(items.count)
    let mrr = ranks.filter { $0 <= 10 }.reduce(0.0) { $0 + 1 / Double($1) } / count
    print("\(test) first \(first), top3 \(top3), paraphrase first \(paraphraseFirst), "
          + "P@1 \(number(Double(first) / count)), P@3 \(number(Double(top3) / (3 * count))), "
          + "R@3 \(number(Double(top3) / count)), MRR@10 \(number(mrr))")
    if first != items.count {
        let missed = items.indices.filter { ranks[$0] != 1 }.map { items[$0].id }
        print("  First-place misses " + missed.joined(separator: ", "))
    }
}

private func lexical(_ items: [Item], from source: String, to target: String) throws {
    let notes = items.enumerated().map { index, row in
        var note = Note(title: "", body: row.pair(target).passage)
        note.id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index + 1))!
        note.updatedAt = Date(timeIntervalSince1970: 0)
        return note
    }
    let positions = Dictionary(uniqueKeysWithValues: notes.indices.map { (notes[$0].id, $0) })
    var durations: [Double] = []
    var checked = 0
    let rankings = try items.map { row -> [Int] in
        let start = now()
        let page = try RecallSearch.find(row.pair(source).query, notes: notes, limit: 10)
        durations.append(now() - start)
        var results: [Int] = []
        for hit in page.items {
            guard let index = positions[hit.citation.noteID] else { throw DaymarkError("Unknown source") }
            let verified = try RecallInspection(anchor: hit.id, source: notes[index])
            guard verified.citation == hit.citation else { throw DaymarkError("Invalid citation") }
            checked += 1
            if !results.contains(index) { results.append(index) }
        }
        return results
    }
    report("Recall \(source)→\(target)", items, rankings)
    print("  \(percentiles(durations)), \(checked) citations round-tripped")
}

private func encode(_ items: [Item], language: String, settings: MemoryEmbeddingSettings,
                    firstRequest: Bool) async throws -> Vectors {
    let embedder = MemoryEmbedder(settings: settings)
    let texts = items.map { $0.pair(language) }
    let label = settings.displayName + " " + language
    if firstRequest {
        let start = now()
        _ = try await embedder.embed([texts[0].query], use: .query)
        print("\(label) first query \(number(now() - start)) ms")
    }
    let start = now()
    let passages = try await embedder.embed(texts.map(\.passage), use: .passage)
    let elapsed = now() - start
    var durations: [Double] = []
    var queries: [[Float]] = []
    for text in texts {
        let tick = now()
        let output = try await embedder.embed([text.query], use: .query)
        durations.append(now() - tick)
        queries.append(output[0])
    }
    print("\(label) batch of \(items.count) passages \(number(elapsed)) ms, warm single queries \(percentiles(durations))")
    return Vectors(passages: passages, queries: queries)
}

private func semantic(_ test: String, _ items: [Item], _ queries: [[Float]], _ documents: [[Float]]) {
    let rankings = queries.map { query in
        let scores: [Double] = documents.map { passage in
            precondition(passage.count == query.count)
            return zip(query, passage).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
        }
        return items.indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
    }
    report(test, items, rankings)
}

private func checkRedirect(_ settings: MemoryEmbeddingSettings) async throws {
    var redirect = settings
    redirect.service.endpoint = String(settings.service.endpoint.dropLast(3)) + "/redirect/v1"
    do {
        _ = try await MemoryEmbedder(settings: redirect).embed(["Synthetic redirect probe"], use: .query)
        throw DaymarkError("The client followed a redirect")
    } catch MemoryEmbeddingError.http(307) {
        print("Loopback redirect refused")
    }
}

private func throughput(_ items: [Item], settings: MemoryEmbeddingSettings) async throws {
    let embedder = MemoryEmbedder(settings: settings)
    var latencies: [Double] = []
    var completed = 0
    let start = now()
    while completed < 10_000 {
        let batch = (completed..<min(completed + 32, 10_000)).map { i -> String in
            let language = languages[i % 2]
            return items[(i / 2) % items.count].pair(language).passage + " [\(i + 1)]"
        }
        let tick = now()
        let vectors = try await embedder.embed(batch, use: .passage)
        latencies.append(now() - tick)
        guard vectors.count == batch.count, vectors.allSatisfy({ $0.count == settings.dimension }) else {
            throw DaymarkError("Incomplete batch")
        }
        completed += vectors.count
    }
    let elapsed = (now() - start) / 1000
    print("E5 throughput \(completed) passages in \(number(elapsed)) s, \(number(Double(completed) / elapsed)) passages/s")
    print("  \(latencies.count) sequential requests, \(percentiles(latencies))")
}

@main private enum Benchmark {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 4, let port = Int(args[1]), (1...65535).contains(port) else {
            throw DaymarkError("Use scripts/embeddings/evaluate.sh")
        }
        let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        guard [24, 32].contains(items.count), Set(items.map(\.id)).count == items.count else {
            throw DaymarkError("Expected a built-in fixture with distinct sources")
        }

        print("Sources \(items.count), paraphrases \(items.filter { $0.form == "paraphrase" }.count)")
        let llama = args[3] == "llama"
        let label = llama ? "Qwen3" : "E5"
        var server = MemoryEmbeddingSettings(provider: .server, service: llama ? .qwen3 : .multilingualE5)
        server.service.endpoint = "http://127.0.0.1:\(port)/v1"
        if args[3] == "throughput" {
            try await throughput(items, settings: server)
            return
        }

        if args[3] == "quality" {
            for source in languages {
                for target in languages { try lexical(items, from: source, to: target) }
            }
            for language in languages {
                let settings = MemoryEmbeddingSettings(provider: language == "en" ? .appleEnglish : .appleKorean)
                guard await settings.appleModelStatus()?.installed == true else {
                    print("Missing Apple \(language) assets, skipping")
                    continue
                }
                let data = try await encode(items, language: language, settings: settings, firstRequest: true)
                semantic("Apple \(language)→\(language)", items, data.queries, data.passages)
            }
        }

        var vectors: [String: Vectors] = [:]
        for language in languages {
            vectors[language] = try await encode(items, language: language, settings: server, firstRequest: vectors.isEmpty)
        }
        for source in languages {
            for target in languages {
                semantic("\(label) \(source)→\(target)", items, vectors[source]!.queries, vectors[target]!.passages)
            }
        }
        if !llama { try await checkRedirect(server) }
    }
}
