import DaymarkCore
import Foundation
import NaturalLanguage

/// Exercise a full Atlas page. Vectors come from the installed sentence
/// model. Calculate every pair again from original, unprojected embeddings.
@main
enum TopicStudy {
    private static let details = [
        "Move the blue textiles out of the sunlight and close the curtains",
        "Ask the volunteer guide to meet the evening train",
        "Serve sourdough and warm soup at the museum cafe",
        "Reserve extra seats at the opening concert",
        "Apply a clear finish to the wooden picture frame",
        "Keep the seedlings under grow lights through spring",
        "Check the temperature in the conservation room",
        "Set up a reading corner for visiting schoolchildren"
    ]

    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Topics.sqlite"))
        let engine = MemoryService(database: db)
        guard let english = NLContextualEmbedding(language: .english), english.hasAvailableAssets else {
            throw DaymarkError("Install Apple’s English contextual model before running this study.")
        }
        try english.load()
        defer { english.unload() }
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements]
        policy.embedding = .init(provider: .appleEnglish)
        try engine.configure(policy)
        let count = MemoryAtlasRequest.pageSize
        for index in 0..<count {
            let passage = "\(details[index % details.count]) before the visit on day \(index + 1)."
            let item = try MemoryEntry(subject: "Exhibit \(index)", predicate: "requires", object: "Checklist \(index)",
                                   category: .semantic, details: passage)
            try db.save(item)
        }
        let progress = try await engine.embedLocally(batches: 200)
        guard progress?.remaining == 0 else { throw DaymarkError("Embedding did not finish.") }
        var request = MemoryAtlasRequest()
        request.lens = .topics
        var durations = [Double]()
        var result: MemoryTopicMap?
        let clock = ContinuousClock()
        for _ in 0..<21 {
            let start = clock.now
            guard let map = try request.read(from: engine).map, map.points.count == count else {
                throw DaymarkError("Missing expected map points.")
            }
            let time = (clock.now - start).components
            durations.append(Double(time.seconds) * 1e3 + Double(time.attoseconds) / 1e15)
            if let previous = result {
                guard zip(previous.points, map.points).allSatisfy({ $0.id == $1.id && $0.x == $1.x && $0.y == $1.y }) else {
                    throw DaymarkError("The same stored vectors must produce the same coordinates.")
                }
            }
            result = map
        }
        guard let map = result else { throw DaymarkError("The map was unavailable.") }
        var reference = [[Double]]()
        var worst = 0.0
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0.0) { $0 + $1.0 * $1.1 } }
        for (i, item) in map.points.enumerated() {
            guard let passage = map.field.excerpt(item.fact) else { throw DaymarkError("Missing passage.") }
            // Independently obtain the same contextual model's token vectors.
            // Summing before unit normalization is equivalent to mean pooling.
            let output = try english.embeddingResult(for: passage, language: .english)
            var vector = [Double](repeating: 0, count: english.dimension)
            var tokens = 0
            output.enumerateTokenVectors(in: passage.startIndex..<passage.endIndex) { row, _ in
                for k in row.indices { vector[k] += row[k] }
                tokens += 1
                return true
            }
            guard tokens > 0, tokens == output.sequenceLength else { throw DaymarkError("Missing token vectors.") }
            let magnitude = sqrt(dot(vector, vector))
            let unit = vector.map { $0 / magnitude }
            for j in 0..<i {
                guard let actual = map.cosine(item.id, map.points[j].id) else { throw DaymarkError("Missing score.") }
                worst = max(worst, abs(dot(unit, reference[j]) - actual))
            }
            reference.append(unit)
        }
        guard worst < 0.00001 else { throw DaymarkError("A score disagreed with Apple's original embedding.") }
        let warm = durations.dropFirst().sorted()
        print("Apple contextual model \(english.modelIdentifier), dimension \(english.dimension)")
        print("Points \(count), pairs \(count * (count - 1) / 2), max cosine error \(worst)")
        print("Retained \(map.retained), 21 identical layouts")
        print("Read time in ms. First \(durations[0]), warm p50 \(warm[9]), warm p95 \(warm[18])")
    }
}
