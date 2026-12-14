import CryptoKit
import Darwin
import Foundation

/// Machine-level installation. No executable path, source location or weight
/// file can be supplied by a workspace, a backup, a command or an MCP client.
public enum LocalQwen {
    public static let size = 639_150_592
    public static let digest = "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439"
    public static let revision = "370f27d7550e0def9b39c1f16d3fbaa13aa67728"
    public static let fileName = "Qwen3-Embedding-0.6B-Q8_0.gguf"
    public static let remote = URL(string: "https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/resolve/\(revision)/\(fileName)")!
    public static let modelCard = URL(string: "https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/tree/\(revision)")!
    static let identity = "qwen3.local.b13265.last.literal.v1." + digest
    static let store = QwenFiles(directory: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("Daymark/Models", isDirectory: true))

    public enum Status: Sendable, Equatable {
        case unsupported, missingHelper, notInstalled, damaged, installed
        public var message: String {
            switch self {
            case .unsupported: return "Local Qwen3 requires a native Apple silicon build. You can connect to a compatible server instead."
            case .missingHelper: return "Use a copy of Daymark packaged with the Qwen3 helper, or choose another model."
            case .notInstalled: return "Search English and Korean together with a single model."
            case .damaged: return "The local model has an unexpected size or format. Check its folder before installing again."
            case .installed: return "Installed and ready. Daymark checks the model before each start."
            }
        }
    }

    static var helperURL: URL? {
        guard let executable = Bundle.main.executableURL else { return nil }
        let bin = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let contents = bin.deletingLastPathComponent()
        guard bin.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
              contents.deletingLastPathComponent().pathExtension == "app" else { return nil }
        let url = contents.appendingPathComponent("Helpers/DaymarkVector")
        guard url.resolvingSymlinksInPath() == url, FileManager.default.isExecutableFile(atPath: url.path) else {
            return nil
        }
        return url
    }

    public static var status: Status {
        #if arch(arm64)
        guard helperURL != nil else { return .missingHelper }
        return store.status
        #else
        return .unsupported
        #endif
    }

    public static var modelFolder: URL { store.directory }
    public static func install(from file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard status == .notInstalled else { throw LocalQwenError.unavailable }
        try store.install(from: file, progress: progress)
    }

    public static func remove() async throws {
        await QwenSupervisor.shared.stop()
        try store.remove()
    }

    public static func unload() {
        QwenSupervisor.shared.unload()
    }
}

public enum LocalQwenError: LocalizedError, Equatable {
    case unavailable, busy, cannotRead, cannotSave, wrongFile, alreadyPresent, failed, transfer
    public var errorDescription: String? {
        switch self {
        case .unavailable: return "Local Qwen3 is unavailable. Check the model in Memory settings."
        case .busy: return "Other Daymark clients are using the local model. Try again in a moment."
        case .cannotRead: return "Choose a readable, local GGUF file."
        case .cannotSave: return "Couldn’t save the verified model. Check access and free space in Application Support."
        case .wrongFile: return "The model doesn’t match the official Qwen3 Embedding 0.6B Q8_0 file. Check the version and try again."
        case .alreadyPresent: return "A file already exists in the model folder. Check it before continuing."
        case .failed: return "The local Qwen3 helper stopped. Check the model and available memory, then try again."
        case .transfer: return "Couldn’t download the complete model from Hugging Face. Try again or choose a file."
        }
    }
}

struct QwenFiles: Sendable {
    let directory: URL
    var model: URL { directory.appendingPathComponent(LocalQwen.fileName) }

    var status: LocalQwen.Status {
        var info = stat()
        guard lstat(model.path, &info) == 0 else { return errno == ENOENT ? .notInstalled : .damaged }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size == LocalQwen.size else { return .damaged }
        return .installed
    }

    func install(from file: URL, progress: @Sendable (Double) -> Void) throws {
        guard file.isFileURL else { throw LocalQwenError.cannotRead }
        let input = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard input >= 0 else { throw LocalQwenError.cannotRead }
        let reader = FileHandle(fileDescriptor: input, closeOnDealloc: true)
        defer { try? reader.close() }
        var info = stat()
        guard fstat(input, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw LocalQwenError.cannotRead }
        guard info.st_size == LocalQwen.size else { throw LocalQwenError.wrongFile }
        try Task.checkCancellation()
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw LocalQwenError.cannotSave
        }
        let temp = directory.appendingPathComponent(".import-\(UUID().uuidString)")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LocalQwenError.cannotSave }
        let writer = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? writer.close(); try? files.removeItem(at: temp) }
        var digest = SHA256()
        var size = 0
        while let data = try reader.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            size += data.count
            guard size <= LocalQwen.size else { throw LocalQwenError.wrongFile }
            digest.update(data: data)
            try writer.write(contentsOf: data)
            progress(Double(size) / Double(LocalQwen.size))
        }
        let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard size == LocalQwen.size, hash == LocalQwen.digest else { throw LocalQwenError.wrongFile }
        try writer.synchronize()
        try writer.close()
        try Task.checkCancellation()
        // Atomically publish the checked file, without replacing an existing
        // entry, another installation or a symlink.
        guard link(temp.path, model.path) == 0 else {
            throw errno == EEXIST ? LocalQwenError.alreadyPresent : LocalQwenError.cannotSave
        }
    }

    func remove() throws {
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              status == .installed, unlink(model.path) == 0 else { throw LocalQwenError.unavailable }
    }
}
