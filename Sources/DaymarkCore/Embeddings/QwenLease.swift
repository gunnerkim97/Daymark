import Darwin
import Foundation

/// A desktop, CLI and several MCP processes can share the same weights. Do
/// not let every new process reserve a separate large Metal context at once.
/// Locks are advisory and contain no client information. A crash or an exit
/// releases the lease even if the empty coordination file stays on disk.
final class QwenLease {
    private let fd: Int32
    static var capacity: Int {
        min(6, max(2, Int(ProcessInfo.processInfo.physicalMemory / (8 << 30))))
    }

    init(in folder: URL, limit: Int = QwenLease.capacity) throws {
        let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw LocalQwenError.unavailable }
        defer { close(directory) }
        for slot in 0..<limit {
            let name = ".qwen-\(slot).lock"
            let flags = O_WRONLY | O_CREAT | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC
            let file = openat(directory, name, flags, 0o600)
            guard file >= 0 else { continue }
            var info = stat()
            if fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
               info.st_uid == geteuid(), info.st_size == 0, info.st_nlink == 1,
               flock(file, LOCK_EX | LOCK_NB) == 0 {
                fd = file
                return
            }
            close(file)
        }
        throw LocalQwenError.busy
    }

    deinit { close(fd) }
}
