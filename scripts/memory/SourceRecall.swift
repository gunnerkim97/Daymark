import DaymarkCore
import Foundation

// Measure source availability before either model request. The search sees
// the natural question alone. Only the scorer sees the required source IDs.
private struct Example: Decodable {
    struct Expectation: Decodable {
        let status: String
        let requiredSources: [Int]
    }
    let id, language, question: String
    let passages: [String]
    let expect: Expectation

    func required() throws -> Set<String> {
        let indexes = expect.requiredSources
        guard indexes.allSatisfy({ (1...passages.count).contains($0) }),
              indexes.isEmpty == (expect.status == "unknown"),
              MemoryAnswer.Status(rawValue: expect.status) != nil else {
            throw DaymarkError("Bad expected sources in " + id)
        }
        let required = Set(indexes.map { passages[$0 - 1] })
        guard required.count == indexes.count else { throw DaymarkError("Repeated source in " + id) }
        return required
    }
}

private struct Score {
    var count = 0, required = 0, found = 0, full = 0, partial = 0, missed = 0
    var nonempty = 0, related = 0
    var misses = [String]()

    mutating func record(_ row: Example, required sources: Set<String>, excerpts: Set<String>, returned: Bool) {
        count += 1
        if returned { nonempty += 1 }
        if !excerpts.isDisjoint(with: row.passages) { related += 1 }
        // Unsupported questions have no gold quotation. Count candidate
        // exposure instead of treating an empty requirement as a success.
        guard !sources.isEmpty else { return }
        let matches = excerpts.intersection(sources).count
        required += sources.count
        found += matches
        if matches == sources.count { full += 1; return }
        if matches > 0 { partial += 1 } else { missed += 1 }
        let absent = row.expect.requiredSources.filter { !excerpts.contains(row.passages[$0 - 1]) }
        misses.append("\(row.id)=\(matches)/\(sources.count) missing #"
                      + absent.map(String.init).joined(separator: "+#"))
    }

    func report(_ mode: String, _ language: String, _ status: String) {
        let coverage = required > 0 ? ["\(found)/\(required)", "\(full)", "\(partial)", "\(missed)"] : ["-", "-", "-", "-"]
        let fields = [mode, language, status, String(count)] + coverage +
            [String(nonempty), String(related), misses.isEmpty ? "-" : misses.joined(separator: ",")]
        print(fields.joined(separator: "\t"))
    }
}

@main
private struct SourceRecall {
    static func main() async throws {
        guard CommandLine.arguments.count == 3, let binary = Bundle.main.executableURL else {
            throw DaymarkError("Run scripts/memory/source-recall.sh")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
        let file = CommandLine.arguments[2]
        let models = root.appendingPathComponent("home/Library/Application Support/Daymark/Models")
        guard root.lastPathComponent.hasPrefix("source-recall."),
              binary.resolvingSymlinksInPath().path == root.appendingPathComponent("Study.app/Contents/MacOS/recall").path,
              LocalQwen.modelFolder.resolvingSymlinksInPath().path == models.path else {
            throw DaymarkError("Expected an isolated study home.")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: "scripts/memory/evidence_eval/questions.json"))
        let rows = try JSONDecoder().decode([Example].self, from: data)
        guard rows.count == 52, Set(rows.map(\.id)).count == 52 else {
            throw DaymarkError("Expected 52 distinct development questions.")
        }
        print("mode\tlanguage\tstatus\tquestions\tsources\tfull\tpartial\tmissed\tnonempty\tfixtureHit\tshortfalls")
        for local in file.isEmpty ? [false] : [false, true] {
            if local {
                guard LocalQwen.status == .notInstalled else { throw DaymarkError("Expected an empty model store.") }
                try await LocalQwen.install(from: URL(fileURLWithPath: file), progress: { _ in })
            }
            for language in ["en", "ko"] {
                try await measure(rows.filter { $0.language == language }, language: language, local: local, root: root)
            }
            if local { try await LocalQwen.remove() }
        }
    }

    static func measure(_ rows: [Example], language: String, local: Bool, root: URL) async throws {
        let mode = local ? "qwen3" : "text"
        let folder = root.appendingPathComponent(mode + "-" + language)
        let db = try Database(url: folder.appendingPathComponent("Study.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.providers = [.library]
        policy.enabled = true
        policy.embedding = .init(provider: local ? .localQwen : .off)
        try service.configure(policy)

        // Each distinct passage gets one stable record. Topics, expected
        // verdicts and project names never become ranking hints or filters.
        var notes = [UUID: String](), seen = Set<String>()
        for passage in rows.flatMap(\.passages) where seen.insert(passage).inserted {
            let number = notes.count + 1
            var note = Note(title: "N\(number)", body: passage)
            note.id = UUID(uuidString: "DA000000-0000-4000-8000-" + String(format: "%012d", number))!
            note.createdAt = Date(timeIntervalSince1970: 1_700_000_000)
            note.updatedAt = note.createdAt
            try db.save(note)
            notes[note.id] = passage
        }
        guard rows.count == 26, notes.count == 34 else { throw DaymarkError("Unexpected fixture size for " + language) }
        _ = try service.synchronize()
        if local {
            guard let report = try await service.embedLocally(batches: 200), report.newVectors > 0,
                  report.remaining == 0, report.unsupported == 0 else {
                throw DaymarkError("Local indexing did not complete for every eligible passage.")
            }
        }
        var scores = [String: Score]()
        for row in rows {
            // Same search limit as the desktop. Count the first six eligible
            // passages, keeping their ranking and any repeated source slots.
            let reply = try await service.retrieve(.init(row.question, budget: .compact, limit: 32))
            guard (reply.receipt.model != nil) == local, reply.receipt.fallback == nil,
                  reply.receipt.estimatedTokens <= MemoryBudget.compact.rawValue else {
                throw DaymarkError("Unexpected retrieval mode or budget for " + row.id)
            }
            let eligible = MemoryAnswer.sources(in: reply).prefix(6)
            let excerpts = Set(eligible.compactMap { source -> String? in
                guard let text = notes[source.proof.source.id], text.utf8.elementsEqual(source.excerpt.utf8) else { return nil }
                return text
            })
            let required = try row.required()
            for label in [row.expect.status, required.isEmpty ? nil : "withEvidence"].compactMap({ $0 }) {
                scores[label, default: Score()].record(row, required: required, excerpts: excerpts, returned: !eligible.isEmpty)
            }
        }
        for label in ["verified", "inferred", "incomplete", "disputed", "unknown", "withEvidence"] {
            scores[label]?.report(mode, language, label)
        }
    }
}
