import Foundation
import DaymarkCore

/// Only the desktop service can populate the vector index. The study passes
/// a disposable workspace and its own copy of a previously verified model.
@main enum AbstentionIndex {
    static func main() async {
        do {
            let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath()
            let file = root.appendingPathComponent("qwen.sqlite")
            let managed = root.appendingPathComponent("home/Library/Application Support/Daymark/Models")
            guard root.lastPathComponent.hasPrefix("daymark-theatre-"),
                  let binary = Bundle.main.executableURL,
                  binary.resolvingSymlinksInPath().path == root.appendingPathComponent("Theatre.app/Contents/MacOS/index").path,
                  Database.defaultURL.resolvingSymlinksInPath().path == file.path,
                  FileManager.default.fileExists(atPath: file.path),
                  LocalQwen.modelFolder.resolvingSymlinksInPath().path == managed.path,
                  LocalQwen.status == .installed else {
                throw DaymarkError("Expected the temporary theatre database, home and local Qwen3 copy.")
            }
            let service = MemoryService(database: try Database(url: file))
            _ = try service.synchronize()
            guard let progress = try await service.embedLocally(batches: 100),
                  progress.remaining == 0, progress.unsupported == 0, progress.newVectors > 0 else {
                throw DaymarkError("Could not finish all local vectors.")
            }
            FileHandle.standardOutput.write(try JSONEncoder().encode(progress))
        } catch {
            FileHandle.standardError.write(Data(error.localizedDescription.utf8))
            exit(1)
        }
    }
}
