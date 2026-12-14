import CryptoKit
import Darwin
import Foundation

struct DeliveryFile: Hashable, Sendable, Encodable {
    let path: String
    let size: Int64
    let sha256: String

    init(path: String, size: Int64, sha256: String) {
        self.path = path.precomposedStringWithCanonicalMapping
        self.size = size
        self.sha256 = sha256
    }

    fileprivate struct Fingerprint: Hashable {
        let size: Int64
        let digest: String
    }

    fileprivate var fingerprint: Fingerprint { Fingerprint(size: size, digest: sha256) }
}

enum DeliveryKind: String, CaseIterable, Hashable, Sendable {
    case identical, changed, missing, added, relocated
}

struct DeliveryChange: Identifiable, Hashable, Sendable {
    let kind: DeliveryKind
    let before: DeliveryFile?
    let after: DeliveryFile?
    var id: String { path }
    var path: String { after?.path ?? before?.path ?? "" }
}

private struct DeliveryIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    static let malformed = Self("Choose a valid version 1 Delivery manifest.")
    static let oversized = Self("Keep a manifest under 16 MiB. Choose a smaller folder.")
    static let tooMany = Self("Choose a smaller folder with up to 25,000 files and 100,000 entries.")
    static let outside = Self("Select a manifest outside the folder being checked.")
    static let changed = Self("An item changed during the scan. Finish copying or editing and try again.")
    static let access = Self("Delivery couldn’t read every item. Check local availability and folder permissions.")
    static let invalidPath = Self("Use visible relative paths up to 64 levels and 1,024 bytes. Avoid control characters, colons and backslashes.")
    static let collision = Self("Two paths overlap or differ only in capitalization. Check the file and folder names.")
}

/// No base URL or file bytes are retained. All input, including programmatically
/// constructed examples, goes through the same validation and ordering.
struct DeliveryManifest: Equatable, Sendable {
    static let fileLimit = 25_000
    static let byteLimit = 16 * 1024 * 1024
    let files: [DeliveryFile]
    let totalBytes: Int64

    init(files: [DeliveryFile]) throws {
        guard files.count <= Self.fileLimit else { throw DeliveryIssue.tooMany }
        var paths = PathTable()
        var total: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            try paths.insert(file.path)
            let (sum, overflow) = total.addingReportingOverflow(file.size)
            guard !overflow, file.size >= 0, file.sha256.utf8.count == 64,
                  file.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
            else { throw DeliveryIssue.malformed }
            total = sum
        }
        self.files = files.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
        self.totalBytes = total
    }

    func encoded() throws -> Data {
        struct Document: Encodable {
            let version = 1
            let files: [DeliveryFile]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Document(files: files))
        guard data.count <= Self.byteLimit else { throw DeliveryIssue.oversized }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= byteLimit else { throw DeliveryIssue.oversized }
        var parser = ManifestParser(bytes: Array(data))
        return try Self(files: parser.document())
    }

    /// Loading is bounded before allocation. Don't interpret any names in the
    /// manifest as URLs. Only an explicit directory scan opens files.
    static func load(_ url: URL) throws -> Self {
        let fd = try openLocal(url, directory: false)
        defer { close(fd) }
        let info = try attributes(fd)
        guard info.st_size >= 0, info.st_size <= byteLimit else { throw DeliveryIssue.oversized }
        var contents = Data()
        contents.reserveCapacity(Int(info.st_size))
        try readChunks(fd, size: info.st_size) { contents.append($0.bindMemory(to: UInt8.self)) }
        guard unchanged(info, try attributes(fd)) else { throw DeliveryIssue.changed }
        return try decode(contents)
    }

    /// Run this blocking scan in a background task. Progress reports completed
    /// visible files and total bytes read, including the file in progress.
    static func scan(_ folder: URL, progress: @Sendable (Int, Int64) -> Void = { _, _ in }) throws -> Self {
        try Task.checkCancellation()
        let fd = try openLocal(folder, directory: true)
        defer { close(fd) }
        var scan = FolderScan()
        try scan.walk(fd, base: "", depth: 0, progress: progress)
        try Task.checkCancellation()
        let manifest = try Self(files: scan.files)
        progress(manifest.files.count, manifest.totalBytes)
        try Task.checkCancellation()
        return manifest
    }

    static func requireOutside(_ url: URL, folder: URL) throws {
        guard url.isFileURL, folder.isFileURL else { throw DeliveryIssue.outside }
        func components(_ location: URL) -> [String] {
            location.standardizedFileURL.pathComponents.map { $0.folding(options: .caseInsensitive, locale: nil) }
        }
        // Resolving the parent separately covers a new file under a symlink
        // to the scanned directory even though the file itself is absent.
        let base = folder.resolvingSymlinksInPath()
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let target = parent.appendingPathComponent(url.lastPathComponent)
        var info = stat()
        guard !url.path.utf8.contains(0),
              !components(url).starts(with: components(folder)),
              !components(target).starts(with: components(base)),
              lstat(url.path, &info) == 0 ? info.st_mode & S_IFMT == S_IFREG : errno == ENOENT
        else { throw DeliveryIssue.outside }
    }

    func compare(to later: Self) -> [DeliveryChange] {
        let prior = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        let next = Dictionary(uniqueKeysWithValues: later.files.map { ($0.path, $0) })
        // Even duplicates at unchanged paths rule out a confident one-to-one
        // match. A same-path replacement takes precedence over a possible move.
        let oldCopies = Dictionary(grouping: files, by: \.fingerprint)
        let newCopies = Dictionary(grouping: later.files, by: \.fingerprint)
        var rows: [DeliveryChange] = []
        var paired = Set<String>()
        for old in files {
            if let file = next[old.path] {
                rows.append(.init(kind: file == old ? .identical : .changed, before: old, after: file))
            } else if oldCopies[old.fingerprint]?.count == 1, let copies = newCopies[old.fingerprint],
                      copies.count == 1, let file = copies.first, prior[file.path] == nil {
                paired.insert(file.path)
                rows.append(.init(kind: .relocated, before: old, after: file))
            } else {
                rows.append(.init(kind: .missing, before: old, after: nil))
            }
        }
        for file in later.files where prior[file.path] == nil && !paired.contains(file.path) {
            rows.append(.init(kind: .added, before: nil, after: file))
        }
        return rows.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
    }
}

// Fold every component, including intermediate directories. Keep the original
// case to distinguish a shared parent from a collision on another Mac.
private struct PathTable {
    struct Node {
        let spelling: String
        let isFile: Bool
        let id: Int
    }
    struct Key: Hashable {
        let parent: Int
        let folded: String
    }
    var nodes: [Key: Node] = [:]

    mutating func insert(_ path: String) throws {
        guard !path.isEmpty, path.utf8.count <= 1_024,
              !path.unicodeScalars.contains(where: {
                  $0 == "\\" || $0 == ":" || $0.properties.generalCategory == .control ||
                  $0.properties.isBidiControl || CharacterSet.newlines.contains($0)
              }) else { throw DeliveryIssue.invalidPath }
        let parts = path.utf8.split(separator: 47, omittingEmptySubsequences: false)
        guard parts.count <= 64 else { throw DeliveryIssue.invalidPath }
        var directory = 0
        for (index, bytes) in parts.enumerated() {
            guard let first = bytes.first, first != 46 else { throw DeliveryIssue.invalidPath }
            let name = String(decoding: bytes, as: UTF8.self)
            let key = Key(parent: directory, folded: name.folding(options: .caseInsensitive, locale: nil))
            let file = index == parts.count - 1
            if let node = nodes[key] {
                guard !file, !node.isFile, node.spelling == name else { throw DeliveryIssue.collision }
                directory = node.id
            } else {
                guard nodes.count < 100_000 else { throw DeliveryIssue.tooMany }
                directory = nodes.count + 1
                nodes[key] = Node(spelling: name, isFile: file, id: directory)
            }
        }
    }
}

private func attributes(_ fd: Int32) throws -> stat {
    var info = stat()
    guard fstat(fd, &info) == 0 else { throw DeliveryIssue.access }
    return info
}

private func unchanged(_ a: stat, _ b: stat) -> Bool {
    a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
    a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
    a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
}

private func checkedOpen(_ parent: Int32, _ name: String, info: stat, directory: Bool) throws -> Int32 {
    guard info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
        throw DeliveryIssue("Choose ordinary files and folders. Links can’t serve as a scan root or manifest.")
    }
    guard info.st_flags & UInt32(SF_DATALESS) == 0 else {
        throw DeliveryIssue("Download cloud-only items before checking this folder.")
    }
    let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (directory ? O_DIRECTORY : 0)
    let fd = openat(parent, name, flags)
    guard fd >= 0 else { throw DeliveryIssue.access }
    do {
        guard unchanged(info, try attributes(fd)) else { throw DeliveryIssue.changed }
        return fd
    } catch { close(fd); throw error }
}

private func openLocal(_ url: URL, directory: Bool) throws -> Int32 {
    guard url.isFileURL else { throw DeliveryIssue.access }
    var info = stat()
    let path = url.path
    guard !path.utf8.contains(0), lstat(path, &info) == 0 else { throw DeliveryIssue.access }
    return try checkedOpen(AT_FDCWD, path, info: info, directory: directory)
}

private func readChunks(_ fd: Int32, size: Int64, consume: (UnsafeRawBufferPointer) throws -> Void) throws {
    var total: Int64 = 0
    guard size >= 0 else { throw DeliveryIssue.access }
    let capacity = Int(min(max(size, 1), 256 * 1_024))
    var bytes = [UInt8](repeating: 0, count: capacity)
    try bytes.withUnsafeMutableBytes { buffer in
        while true {
            try Task.checkCancellation()
            let count = Darwin.read(fd, buffer.baseAddress, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw DeliveryIssue.access }
            if count == 0 { break }
            guard count <= size - total else { throw DeliveryIssue.changed }
            total += Int64(count)
            try consume(UnsafeRawBufferPointer(rebasing: buffer.prefix(count)))
        }
    }
    guard total == size else { throw DeliveryIssue.changed }
}

private struct FolderScan {
    var files: [DeliveryFile] = []
    var entries = 0
    var bytes: Int64 = 0
    var lastProgress: Int64 = 0
    private static let digits = Array("0123456789abcdef".utf8)

    private static func hex(_ digest: SHA256.Digest) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // Use descriptor-relative operations throughout. A directory exchanged
    // with a symlink halfway through scanning cannot redirect a later open.
    mutating func walk(_ fd: Int32, base: String, depth: Int, progress: @Sendable (Int, Int64) -> Void) throws {
        guard depth < 64 else { throw DeliveryIssue.invalidPath }
        let initial = try attributes(fd)
        let copy = dup(fd)
        guard copy >= 0 else { throw DeliveryIssue.access }
        guard let dir = fdopendir(copy) else { close(copy); throw DeliveryIssue.access }
        defer { closedir(dir) }
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(dir) else {
                guard errno == 0 else { throw DeliveryIssue.access }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            guard let offset = MemoryLayout<dirent>.offset(of: \.d_name) else { throw DeliveryIssue.access }
            let raw = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry).advanced(by: offset), count: length)
            if raw.elementsEqual([46]) || raw.elementsEqual([46, 46]) { continue }
            entries += 1
            guard entries <= 100_000 else { throw DeliveryIssue.tooMany }
            guard raw.first != 46 else { continue }
            guard let name = String(bytes: raw, encoding: .utf8) else { throw DeliveryIssue.invalidPath }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw DeliveryIssue.access }
            let kind = info.st_mode & S_IFMT
            guard kind != S_IFLNK, info.st_flags & UInt32(UF_HIDDEN) == 0 else { continue }
            let path = base + name
            let isFolder = kind == S_IFDIR
            let item = try checkedOpen(fd, name, info: info, directory: isFolder)
            defer { close(item) }
            var finderInfo = [UInt8](repeating: 0, count: 32)
            let found = fgetxattr(item, "com.apple.FinderInfo", &finderInfo, finderInfo.count, 0, 0)
            guard found >= 0 || errno == ENOATTR || errno == ENOTSUP else { throw DeliveryIssue.access }
            if found >= 10 && finderInfo[8] & 0x40 != 0 { continue }
            if isFolder {
                try walk(item, base: path + "/", depth: depth + 1, progress: progress)
            } else {
                guard files.count < DeliveryManifest.fileLimit else { throw DeliveryIssue.tooMany }
                var hash = SHA256()
                try readChunks(item, size: info.st_size) { buffer in
                    let (sum, overflow) = bytes.addingReportingOverflow(Int64(buffer.count))
                    guard !overflow else { throw DeliveryIssue.tooMany }
                    bytes = sum
                    hash.update(bufferPointer: buffer)
                    if bytes - lastProgress >= 4 * 1_024 * 1_024 {
                        lastProgress = bytes
                        progress(files.count, bytes)
                    }
                }
                let digest = Self.hex(hash.finalize())
                files.append(DeliveryFile(path: path, size: info.st_size, sha256: digest))
                if files.count.isMultiple(of: 32) { progress(files.count, bytes) }
            }
            guard unchanged(info, try attributes(item)) else { throw DeliveryIssue.changed }
        }
        guard unchanged(initial, try attributes(fd)) else { throw DeliveryIssue.changed }
    }
}

/// Small, bounded grammar for this one JSON format. Keyed containers alone
/// accept duplicate keys and silently discard one value. A path, size, hash
/// or version must have exactly one meaning before a comparison can proceed.
private struct ManifestParser {
    let bytes: [UInt8]
    var index = 0

    mutating func document() throws -> [DeliveryFile] {
        try expect(123) // {
        var version = false
        var files: [DeliveryFile]?
        while true {
            let key = try string()
            try expect(58) // :
            switch key {
            case "version" where !version:
                guard try integer() == 1 else { throw DeliveryIssue.malformed }
                version = true
            case "files" where files == nil:
                files = try fileArray()
            default: throw DeliveryIssue.malformed
            }
            if !take(44) { break }
        }
        try expect(125) // }
        space()
        guard index == bytes.count, version, let files else { throw DeliveryIssue.malformed }
        return files
    }

    mutating func fileArray() throws -> [DeliveryFile] {
        try expect(91) // [
        var files = [DeliveryFile]()
        if take(93) { return files }
        while true {
            try Task.checkCancellation()
            guard files.count < DeliveryManifest.fileLimit else { throw DeliveryIssue.tooMany }
            try expect(123)
            var path: String?, size: Int64?, digest: String?
            while true {
                let key = try string()
                try expect(58)
                switch key {
                case "path" where path == nil: path = try string()
                case "size" where size == nil: size = try integer()
                case "sha256" where digest == nil: digest = try string()
                default: throw DeliveryIssue.malformed
                }
                if !take(44) { break }
            }
            try expect(125)
            guard let path, let size, let digest else { throw DeliveryIssue.malformed }
            files.append(.init(path: path, size: size, sha256: digest))
            if !take(44) { break }
        }
        try expect(93) // ]
        return files
    }

    mutating func space() {
        while index < bytes.count {
            switch bytes[index] {
            case 9, 10, 13, 32: index += 1
            default: return
            }
        }
    }

    mutating func take(_ byte: UInt8) -> Bool {
        space()
        guard index < bytes.count, bytes[index] == byte else { return false }
        index += 1
        return true
    }

    mutating func expect(_ byte: UInt8) throws {
        guard take(byte) else { throw DeliveryIssue.malformed }
    }

    mutating func integer() throws -> Int64 {
        space()
        let start = index
        while index < bytes.count && (48...57).contains(bytes[index]) {
            index += 1
            guard index - start <= 19 else { throw DeliveryIssue.malformed }
        }
        guard index > start, bytes[start] != 48 || index - start == 1,
              let n = Int64(String(decoding: bytes[start..<index], as: UTF8.self)) else {
            throw DeliveryIssue.malformed
        }
        return n
    }

    mutating func string() throws -> String {
        try expect(34) // "
        let start = index
        var escaped = false
        while index < bytes.count, index - start <= 8_192 {
            let byte = bytes[index]
            guard byte >= 32 else { throw DeliveryIssue.malformed }
            index += 1
            if byte == 34 {
                if escaped {
                    let data = Data(bytes[(start - 1)..<index])
                    guard let value = try? JSONDecoder().decode(String.self, from: data) else { throw DeliveryIssue.malformed }
                    return value
                }
                guard let value = String(bytes: bytes[start..<(index - 1)], encoding: .utf8) else {
                    throw DeliveryIssue.malformed
                }
                return value
            }
            if byte == 92 {
                escaped = true
                index += 1
            }
        }
        throw DeliveryIssue.malformed
    }
}
