import Darwin
import Foundation

/// One warm model per process. All process and pipe access is on the serial
/// queue, never on the main thread or a Swift cooperative executor thread.
final class QwenSupervisor: @unchecked Sendable {
    static let shared = QwenSupervisor()
    private let queue = DispatchQueue(label: "app.daymark.embeddings.qwen", qos: .userInitiated)
    private var session: QwenSession?
    private var expiry: DispatchWorkItem?
    private let custom: (URL, QwenFiles)?

    private init() { custom = nil }
    #if DEBUG
    init(testHelper: URL, store: QwenFiles) { custom = (testHelper, store) }
    #endif

    func embed(_ texts: [String], use: MemoryEmbeddingUse) async throws -> [[Float]] {
        let control = QwenRequest()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let output: [[Float]] = try await withCheckedThrowingContinuation { promise in
                queue.async {
                    do {
                        try control.check()
                        let files = self.custom?.1 ?? LocalQwen.store
                        guard let helper = self.custom?.0 ?? LocalQwen.helperURL,
                              files.status == .installed else { throw LocalQwenError.unavailable }
                        let stamp = try QwenStamp(files.model)
                        if self.session?.child.isRunning != true || self.session?.stamp != stamp {
                            self.close()
                            self.session = try QwenSession(helper, files.model, stamp: stamp, control: control)
                        }
                        guard let session = self.session else { throw LocalQwenError.failed }
                        let batch = texts.map { MemoryEmbeddingTemplate.qwen3.prepare($0, for: use) }
                        let result = try session.request(batch, control: control)
                        guard try QwenStamp(files.model) == stamp else { throw LocalQwenError.unavailable }
                        self.expiry?.cancel()
                        let release = DispatchWorkItem { [weak self] in self?.close() }
                        self.expiry = release
                        let command = Bundle.main.executableURL?.lastPathComponent == "daymarkctl"
                        self.queue.asyncAfter(deadline: .now() + .seconds(command ? 8 : 45), execute: release)
                        promise.resume(returning: result)
                    } catch {
                        self.close()
                        promise.resume(throwing: error)
                    }
                }
            }
            try Task.checkCancellation()
            return output
        } onCancel: { control.cancel() }
    }

    func unload() { queue.async { self.close() } }
    func stop() async {
        await withCheckedContinuation { done in queue.async { self.close(); done.resume() } }
    }
    private func close() {
        expiry?.cancel()
        expiry = nil
        session?.stop()
        session = nil
    }
}

private final class QwenRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private let end = ContinuousClock.now.advanced(by: .seconds(180))
    func cancel() { lock.withLock { cancelled = true } }
    func check() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
        if ContinuousClock.now >= end { throw LocalQwenError.failed }
    }
}

private struct QwenStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let changed: Int
    let fraction: Int

    init(_ file: URL) throws {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == LocalQwen.size else { throw LocalQwenError.unavailable }
        device = info.st_dev
        inode = info.st_ino
        changed = info.st_ctimespec.tv_sec
        fraction = info.st_ctimespec.tv_nsec
    }
}

private final class QwenSession {
    let child = Process()
    let stamp: QwenStamp
    private let lease: QwenLease
    private let input = Pipe()
    private let output = Pipe()
    private var writer: Int32 { input.fileHandleForWriting.fileDescriptor }
    private var reader: Int32 { output.fileHandleForReading.fileDescriptor }

    init(_ helper: URL, _ model: URL, stamp: QwenStamp, control: QwenRequest) throws {
        self.stamp = stamp
        lease = try QwenLease(in: model.deletingLastPathComponent())
        child.executableURL = helper
        child.arguments = [model.path]
        child.environment = ["PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory()]
        child.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        child.qualityOfService = .utility
        guard fcntl(writer, F_SETNOSIGPIPE, 1) != -1, fcntl(writer, F_SETFL, O_NONBLOCK) != -1,
              fcntl(reader, F_SETFL, O_NONBLOCK) != -1 else { throw LocalQwenError.failed }
        do {
            try child.run()
            // The child verifies the model before any passage crosses the pipe.
            guard try receive(4, control) == Data("DMV1".utf8) else { throw LocalQwenError.failed }
        } catch {
            stop()
            try control.check()
            if child.processIdentifier > 0 && !child.isRunning && child.terminationStatus == 2 {
                throw LocalQwenError.wrongFile
            }
            throw LocalQwenError.failed
        }
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if child.isRunning { child.terminate() }
    }

    func request(_ texts: [String], control: QwenRequest) throws -> [[Float]] {
        guard (1...32).contains(texts.count) else { throw MemoryEmbeddingError.invalidBatch }
        var packet = Data()
        func append(_ count: Int) {
            withUnsafeBytes(of: UInt32(count).littleEndian) { packet.append(contentsOf: $0) }
        }
        append(texts.count)
        for text in texts {
            guard (1...4224).contains(text.utf8.count) else { throw MemoryEmbeddingError.invalidBatch }
            append(text.utf8.count)
            packet.append(contentsOf: text.utf8)
        }
        try packet.withUnsafeBytes { data in
            try transfer(UnsafeMutableRawPointer(mutating: data.baseAddress!), count: data.count,
                         sending: true, control: control)
        }
        let header = try receive(4, control)
        let count = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard count == texts.count else { throw LocalQwenError.failed }
        let dimension = 1024
        let bytes = try receive(texts.count * dimension * 4, control)
        return try bytes.withUnsafeBytes { data in
            try texts.indices.map { row in
                let vector = (0..<dimension).map { column in
                    let offset = (row * dimension + column) * 4
                    return Float(bitPattern: UInt32(littleEndian: data.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
                }
                return try MemoryEmbedder.normalized(vector, dimension: dimension)
            }
        }
    }

    private func receive(_ count: Int, _ control: QwenRequest) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { target in
            try transfer(target.baseAddress!, count: target.count, sending: false, control: control)
        }
        return data
    }

    private func transfer(_ buffer: UnsafeMutableRawPointer, count: Int, sending: Bool,
                          control: QwenRequest) throws {
        let fd = sending ? writer : reader
        let events = Int16(sending ? POLLOUT : POLLIN)
        var item = pollfd(fd: fd, events: events, revents: 0)
        var offset = 0
        while offset < count {
            try control.check()
            let ready = poll(&item, 1, 80)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0, item.revents & events != 0 else { throw LocalQwenError.failed }
            let cursor = buffer.advanced(by: offset)
            let n = sending ? Darwin.write(fd, cursor, count - offset) : Darwin.read(fd, cursor, count - offset)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw LocalQwenError.failed }
            offset += n
        }
    }
}
