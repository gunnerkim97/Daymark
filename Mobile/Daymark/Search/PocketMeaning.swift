import Foundation
import NaturalLanguage

/// Per-sheet state. Cache only record vectors from one filtered snapshot
/// and one model. Query vectors and source strings never enter the cache.
struct PocketMeaningIndex {
    static let recordLimit = 40
    static let searchLimit = 40

    enum Language: String, Sendable {
        case english = "English", korean = "Korean"

        // Follow the desktop Apple models' script boundaries. English and
        // Korean vector spaces are separate even when dimensions match.
        static func script(of text: String) -> Self? {
            func matches(_ pattern: String) -> Bool {
                text.range(of: pattern, options: .regularExpression) != nil
            }
            if matches(#"\p{Hangul}"#) {
                return matches(#"[\p{Letter}&&[^\p{Hangul}\p{Han}\p{Latin}]]"#) ? nil : .korean
            }
            return matches(#"\p{Latin}"#) && !matches(#"[\p{Letter}&&[^\p{Latin}]]"#) ? .english : nil
        }
    }

    enum Problem: Error {
        case assets, inference
    }

    enum Status: Equatable, Sendable {
        case ready(Language, Int), missing(Language), noExcerpts(Language)
        case tag, short, long, unsupported, exhausted, failed

        var label: String {
            switch self {
            case let .ready(language, count):
                return "Apple \(language.rawValue) compared \(count) " + (count == 1 ? "excerpt." : "excerpts.")
            case let .missing(language):
                return "The Apple \(language.rawValue) model is unavailable on this device. Text and links still work."
            case let .noExcerpts(language):
                return "No additional \(language.rawValue) excerpts in the recent records for this filter."
            case .tag: return "Remove #tags to compare meaning. Tags use text search."
            case .short: return "Enter at least two characters to compare meaning."
            case .long: return "Shorten the query to 240 characters to compare meaning."
            case .unsupported: return "Meaning supports English and Korean. Try text or links for this query."
            case .exhausted: return "This session reached its search limit. Switch Meaning off and on to start again."
            case .failed: return "The model could not compare these excerpts. Text and links still work."
            }
        }
    }

    struct Report: Sendable {
        let status: Status
        var matches: [PocketConnections.Match] = []
    }

    private struct Scope: Equatable {
        let graph: UUID
        let kind: WorkReference.Kind?
        let language: Language
    }

    private var scope: Scope?
    private var cache: [WorkReference: [Double]] = [:]
    private var searches = 0

    mutating func search(_ text: String, in graph: PocketConnections, kind: WorkReference.Kind?,
                         excluding existing: PocketConnections.Results,
                         vector: (String, Language) throws -> [Double]) throws -> Report {
        try Task.checkCancellation()
        guard text.unicodeScalars.count <= 240 else { return Report(status: .long) }
        guard text.count >= 2 else { return Report(status: .short) }
        guard !text.split(whereSeparator: \.isWhitespace).contains(where: { $0.hasPrefix("#") }) else {
            return Report(status: .tag)
        }
        guard let language = Language.script(of: text) else { return Report(status: .unsupported) }
        let request = Scope(graph: graph.id, kind: kind, language: language)
        if request != scope {
            cache.removeAll()
            scope = request
        }
        guard searches < Self.searchLimit else { return Report(status: .exhausted) }
        let visible = Set((existing.direct + existing.linked).map(\.id))
        let excerpts = try graph.meaningExcerpts(kind: kind, limit: Self.recordLimit)
            .filter { Language.script(of: $0.1) == language }
        guard excerpts.contains(where: { !visible.contains($0.0.id) }) else {
            return Report(status: .noExcerpts(language))
        }
        do {
            let query = try Self.unit(vector(text, language))
            searches += 1
            var rows = [(WorkVertex, [Double])]()
            for (vertex, excerpt) in excerpts {
                try Task.checkCancellation()
                let value: [Double]
                if let cached = cache[vertex.id] {
                    value = cached
                } else {
                    value = try Self.unit(vector(excerpt, language))
                    guard value.count == query.count else { throw Problem.inference }
                    cache[vertex.id] = value
                }
                guard value.count == query.count else { throw Problem.inference }
                rows.append((vertex, value))
            }
            try Task.checkCancellation()
            let matches = try Self.rank(rows, query: query, language: language, excluding: visible)
            return Report(status: .ready(language, rows.count), matches: matches)
        } catch is CancellationError {
            throw CancellationError()
        } catch Problem.assets {
            return Report(status: .missing(language))
        } catch {
            return Report(status: .failed)
        }
    }

    private static func unit(_ vector: [Double]) throws -> [Double] {
        guard (1...4096).contains(vector.count) else { throw Problem.inference }
        let length = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        guard length.isFinite, length > 0 else { throw Problem.inference }
        return vector.map { $0 / length }
    }

    private static func rank(_ rows: [(WorkVertex, [Double])], query: [Double], language: Language,
                             excluding visible: Set<WorkReference>) throws -> [PocketConnections.Match] {
        // Contextual vectors often share a large common component. Subtract
        // the excerpt mean when there is enough variation to estimate it.
        var mean = Array(repeating: 0.0, count: query.count)
        if rows.count >= 6 {
            for (_, value) in rows {
                for i in mean.indices { mean[i] += value[i] / Double(rows.count) }
            }
        }
        let center = rows.count >= 6 && mean.reduce(0) { $0 + $1 * $1 } < 0.999
        func adjusted(_ value: [Double]) -> [Double]? {
            center ? try? unit(zip(value, mean).map(-)) : value
        }
        guard let needle = adjusted(query) else { return [] }
        // Heuristic cosine cutoffs for suggestions, never confidence scores.
        let floor = center ? 0.12 : (language == .english ? 0.82 : 0.72)
        var scores = [(vertex: WorkVertex, score: Double)]()
        for (vertex, value) in rows {
            try Task.checkCancellation()
            guard !visible.contains(vertex.id), let adjustedValue = adjusted(value) else { continue }
            let score = zip(needle, adjustedValue).reduce(0) { $0 + $1.0 * $1.1 }
            if score >= floor { scores.append((vertex, score)) }
        }
        // Stable sorting retains the graph's recency order for equal scores.
        return scores.sorted { $0.score > $1.score }.prefix(4).map { .init(vertex: $0.vertex, reason: nil) }
    }
}

/// The Natural Language model lives entirely on this actor. Dropping the
/// session when the switch turns off also releases the document cache.
actor PocketMeaningSession {
    nonisolated let id = UUID()
    private var index = PocketMeaningIndex()
    private let model = LocalModel()

    func search(_ text: String, in graph: PocketConnections, kind: WorkReference.Kind?,
                excluding existing: PocketConnections.Results) throws -> PocketMeaningIndex.Report {
        try index.search(text, in: graph, kind: kind, excluding: existing, vector: model.encode)
    }

    private final class LocalModel {
        private var loaded: NLContextualEmbedding?
        private var active: NLLanguage?
        deinit { loaded?.unload() }

        func encode(_ text: String, _ language: PocketMeaningIndex.Language) throws -> [Double] {
            try Task.checkCancellation()
            let requested: NLLanguage = language == .english ? .english : .korean
            if requested != active {
                loaded?.unload()
                loaded = nil
                active = nil
                guard let model = NLContextualEmbedding(language: requested), model.hasAvailableAssets else {
                    throw PocketMeaningIndex.Problem.assets
                }
                try model.load()
                loaded = model
                active = requested
            }
            guard let source = loaded, source.hasAvailableAssets else { throw PocketMeaningIndex.Problem.assets }
            guard (1...4096).contains(source.dimension) else { throw PocketMeaningIndex.Problem.inference }
            try Task.checkCancellation()
            return try autoreleasepool {
                let result = try source.embeddingResult(for: text, language: requested)
                var total = Array(repeating: 0.0, count: source.dimension)
                var count = 0
                result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { values, _ in
                    guard !Task.isCancelled, values.count == total.count else { return false }
                    for i in total.indices { total[i] += values[i] }
                    count += 1
                    return true
                }
                try Task.checkCancellation()
                guard count > 0, count == result.sequenceLength else { throw PocketMeaningIndex.Problem.inference }
                // The normalized token sum equals the normalized mean.
                return total
            }
        }
    }
}
