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

    private static func prepare() async throws -> [UUID] {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath()
        let managed = root.appendingPathComponent("home/Library/Application Support/Daymark/Models")
        let db = root.appendingPathComponent("test.sqlite")
        guard root.lastPathComponent.hasPrefix("daymark-qwen-"),
              let binary = Bundle.main.executableURL,
              binary.resolvingSymlinksInPath().path == root.appendingPathComponent("Study.app/Contents/MacOS/fixture").path,
              Database.defaultURL.resolvingSymlinksInPath().path == db.path,
              !FileManager.default.fileExists(atPath: db.path),
              LocalQwen.modelFolder.resolvingSymlinksInPath().path == managed.path,
              LocalQwen.status == .installed else {
            throw DaymarkError("Expected a disposable home, model folder and new database.")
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
        let passages = try JSONDecoder().decode([String].self, from: data)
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
        return ids
    }
}
