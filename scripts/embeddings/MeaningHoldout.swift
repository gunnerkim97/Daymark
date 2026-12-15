import DaymarkCore
import Foundation

/// Exercise the same local service as Mac Quick Search, including the normal
/// Memory projection, query instruction, Rust index and source checks.
@main private enum MeaningHoldout {
    private struct Sample: Decodable {
        struct Text: Decodable {
            let passage, query: String
        }
        let id: String
        let en, ko: Text
        func text(_ language: String) -> Text { language == "en" ? en : ko }
    }

    private struct Result: Encodable {
        let queryLanguage, noteLanguage, target: String
        let missing: Bool
        let suggestions: [String]
    }

    private static let languages = ["en", "ko"]
    private static let withheld: Set<String> = ["cartons", "podcast", "plumbing", "costume"]

    static func main() async {
        do {
            let rows = try await study()
            FileHandle.standardOutput.write(try JSONEncoder().encode(rows))
        } catch {
            FileHandle.standardError.write(Data("Holdout failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func study() async throws -> [Result] {
        let files = FileManager.default
        let root = URL(fileURLWithPath: files.currentDirectoryPath).resolvingSymlinksInPath()
        let url = Database.defaultURL
        guard CommandLine.arguments.count == 2, let language = CommandLine.arguments.last,
              languages.contains(language), root.lastPathComponent.hasPrefix("daymark-holdout-"),
              Bundle.main.executableURL?.resolvingSymlinksInPath().path ==
                root.appendingPathComponent("Study.app/Contents/MacOS/fixture").path,
              url.deletingLastPathComponent().resolvingSymlinksInPath().path == root.path,
              url.lastPathComponent == "\(language).sqlite",
              !(try files.contentsOfDirectory(atPath: root.path)).contains(url.lastPathComponent),
              LocalQwen.modelFolder.resolvingSymlinksInPath().path ==
                root.appendingPathComponent("home/Library/Application Support/Daymark/Models").path,
              LocalQwen.status == .installed else {
            throw DaymarkError("Expected a fresh private workspace and a verified local helper and model.")
        }
        let samples = try JSONDecoder().decode([Sample].self, from: FileHandle.standardInput.readDataToEndOfFile())
        let labels = Set(samples.map(\.id))
        guard labels.count == 24, labels.count == samples.count, withheld.isSubset(of: labels) else {
            throw DaymarkError("Expected the original bilingual holdout.")
        }
        let database = try Database(url: url)
        let service = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.providers = [.library]
        policy.enabled = true
        policy.embedding = .init(provider: .localQwen)
        try service.configure(policy)
        var records = [UUID: String]()
        for (index, sample) in samples.enumerated() {
            // Memory requires a nonempty name. Keep identifiers and answer
            // labels out of the indexed text, using only a neutral number.
            var note = Note(title: String(index + 1), body: sample.text(language).passage)
            note.id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index + 1))!
            note.updatedAt = Date(timeIntervalSince1970: Double(index))
            try database.save(note)
            records[note.id] = sample.id
        }
        var rows = [Result]()
        for missing in [false, true] {
            if missing {
                for (id, label) in records where withheld.contains(label) {
                    try database.delete(Note.self, id: id)
                }
                records = records.filter { !withheld.contains($0.value) }
            }
            _ = try service.synchronize()
            _ = try await service.embedLocally(batches: 32)
            let stats = try service.stats()
            guard stats.sources == records.count, stats.pendingVectors == 0,
                  Set(try database.all(Note.self).map(\.id)) == Set(records.keys) else {
                throw DaymarkError("The local index did not cover exactly the intended corpus.")
            }
            let before = database.version
            for source in languages {
                for sample in samples where !missing || withheld.contains(sample.id) {
                    let page = try await service.meaningSearch(sample.text(source).query, only: .note, limit: 12)
                    guard page.status == .ready else {
                        throw DaymarkError("Meaning search did not complete (\(page.status)).")
                    }
                    let suggestions = try page.results.map { result -> String in
                        guard result.hit.kind == .note, let label = records[result.hit.id] else {
                            throw DaymarkError("Unexpected or removed source returned.")
                        }
                        return label
                    }
                    guard Set(suggestions).count == suggestions.count, suggestions.count <= 12 else {
                        throw DaymarkError("Duplicate or excess suggestions.")
                    }
                    rows.append(Result(queryLanguage: source, noteLanguage: language, target: sample.id,
                                       missing: missing, suggestions: suggestions))
                }
            }
            guard database.version == before, try service.receipts().isEmpty else {
                throw DaymarkError("Queries changed the workspace or recorded a lookup.")
            }
        }
        return rows
    }
}
