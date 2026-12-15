import DaymarkCore
import Foundation

/// Seed one disposable desktop Memory index. The packaged CLI has no operation
/// that grants itself model access or submits unreviewed batches to the index.
@main enum PackageFixture {
    static func main() async {
        do {
            let entries = try await prepare()
            let data = try JSONEncoder().encode(entries)
            FileHandle.standardOutput.write(data)
        } catch {
            FileHandle.standardError.write(Data("Synthetic index failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private struct Samples: Decodable {
        let passages: [String]
        let queries: [String]
    }

    private static func prepare() async throws -> [UUID] {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath()
        let managed = root.appendingPathComponent("home/Library/Application Support/Daymark/Models")
        let db = root.appendingPathComponent("test.sqlite")
        guard root.lastPathComponent.hasPrefix("daymark-qwen-"),
              let binary = Bundle.main.executableURL,
              binary.resolvingSymlinksInPath().path == root.appendingPathComponent("Study.app/Contents/MacOS/fixture").path else {
            throw DaymarkError("Expected the fixture executable in its private temporary directory.")
        }
        // Foundation can shorten /private/var to /var only for an existing
        // path. Compare the existing parents before checking the new name.
        let candidate = Database.defaultURL
        guard candidate.deletingLastPathComponent().resolvingSymlinksInPath().path == root.path,
              candidate.lastPathComponent == db.lastPathComponent,
              !(try FileManager.default.contentsOfDirectory(atPath: root.path)).contains(db.lastPathComponent) else {
            throw DaymarkError("Expected a new database in the temporary directory.")
        }
        guard LocalQwen.modelFolder.resolvingSymlinksInPath().path == managed.path else {
            throw DaymarkError("The temporary application support folder did not resolve inside the fixture home.")
        }
        guard LocalQwen.status == .installed else {
            throw DaymarkError("Cannot use the isolated model. \(LocalQwen.status.message)")
        }
        let database = try Database(url: db)
        let service = MemoryService(database: database)
        var settings = MemoryPolicy()
        settings.providers = [.library]
        settings.enabled = true
        settings.allowTools = true
        settings.embedding = .init(provider: .localQwen)
        try service.configure(settings)
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let samples = try JSONDecoder().decode(Samples.self, from: data)
        let passages = samples.passages
        guard !passages.isEmpty, passages.count == samples.queries.count else {
            throw DaymarkError("Expected paired queries and synthetic passages.")
        }
        var ids = [UUID]()
        for (index, text) in passages.enumerated() {
            let note = Note(title: "Sample \(index + 1)", body: text)
            try database.save(note)
            ids.append(note.id)
        }
        _ = try service.synchronize()
        guard let created = try await service.embedLocally(batches: 20),
              created.newVectors > 0, created.remaining == 0 else {
            throw DaymarkError("Local model did not complete all pending inputs.")
        }
        let before = database.version
        for (position, query) in samples.queries.enumerated() {
            let result = try await service.meaningSearch(query, only: .note)
            guard result.status == .ready, result.results.first?.hit.id == ids[position] else {
                throw DaymarkError("Meaning search missed synthetic source \(position + 1) (\(result.status)).")
            }
        }
        guard try service.receipts().isEmpty, database.version == before else {
            throw DaymarkError("Live search changed the workspace or created a retrieval receipt.")
        }
        return ids
    }
}
