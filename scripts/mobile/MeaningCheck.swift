import Foundation
import NaturalLanguage

/// Host-only entry point for scripts/mobile/check-meaning.sh.
@main
struct MeaningCheck {
    struct Example: Decodable {
        struct Pair: Decodable {
            let query: String
            let passage: String
        }

        let id: String
        let en: Pair
        let ko: Pair
    }

    static func main() async {
        do {
            try PocketMeaningChecks.run { print("PASS", $0) }
            let data = try Data(contentsOf: URL(fileURLWithPath: "holdout.json"))
            let examples = try JSONDecoder().decode([Example].self, from: data)
            let limit = min(PocketMeaningIndex.recordLimit, PocketMeaningIndex.searchLimit)
            guard (1...limit).contains(examples.count), Set(examples.map(\.id)).count == examples.count else {
                throw DaymarkError("Expected 1…\(limit) distinct paired examples within one search session.")
            }
            let english = try await measure(examples.map(\.en), language: .english)
            let korean = try await measure(examples.map(\.ko), language: .korean)
            if !english || !korean { exit(77) }
        } catch {
            FileHandle.standardError.write(Data("FAIL \(error)\n".utf8))
            exit(1)
        }
    }

    /// Each query's target is the note made from its paired passage. Distinct
    /// timestamps ensure ties are stable. No title, tag or link leaks the ID.
    private static func measure(_ pairs: [Example.Pair], language: PocketMeaningIndex.Language) async throws -> Bool {
        let apple: NLLanguage = language == .english ? .english : .korean
        guard let model = NLContextualEmbedding(language: apple), model.hasAvailableAssets else {
            print("SKIP", language.rawValue, "model unavailable on this Mac")
            return false
        }
        print(language.rawValue, model.modelIdentifier, "revision", model.revision, "dimensions", model.dimension)
        let notes = pairs.enumerated().map { index, pair in
            var note = Note(title: "", body: pair.passage)
            note.updatedAt = Date(timeIntervalSince1970: TimeInterval(index))
            return note
        }
        let graph = try PocketConnections(.init(tasks: [], projects: [], notes: notes))
        let session = PocketMeaningSession()
        var direct = 0, first = 0, topFour = 0, empty = 0
        for (index, pair) in pairs.enumerated() {
            let target = WorkReference(.note, notes[index].id)
            let text = try graph.search(pair.query, kind: nil)
            let result = try await session.search(pair.query, in: graph, kind: nil, excluding: text)
            guard result.status == .ready(language, pairs.count), result.matches.count <= 4 else {
                throw DaymarkError("\(language.rawValue) example \(index + 1) could not be scored. \(result.status.label)")
            }
            if text.direct.contains(where: { $0.id == target }) { direct += 1 }
            if result.matches.first?.id == target { first += 1 }
            if result.matches.contains(where: { $0.id == target }) { topFour += 1 }
            if result.matches.isEmpty { empty += 1 }
        }
        print(language.rawValue, "queries", pairs.count, "text hits", direct, "first", first,
              "top four", topFour, "no suggestions", empty)
        return true
    }
}
