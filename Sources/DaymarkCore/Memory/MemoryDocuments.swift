import Darwin
import Foundation

/// Review snapshots in memory before importing. Only name, content, project
/// and date are persisted. There is no directory watcher or path permission.
public struct MemoryImport: Sendable {
    public struct Item: Sendable, Identifiable, Equatable {
        public let id: UUID
        public let name: String
        public let text: String
        public let digest: String
        public var bytes: Int { text.utf8.count }
        fileprivate let original: URL
    }

    public static let fileLimit = 120
    public static let byteLimit = 6_000_000
    public let items: [Item]
    public let skipped: Int
    public let stoppedAtLimit: Bool
    public let inspected: Int
    private static let extensions: Set<String> = [
        "txt","md","markdown","mdx","org","rst","adoc","tex","swift","rs","m","mm","c","h","cpp","hpp",
        "py","ts","js","jsx","tsx","go","java","kt","kts","rb","css","html","sql","scala","lua","dart"
    ]
    static let ignored: Set<String> = [
        "build","node_modules","dist","target","vendor","pods","deriveddata","cache","__pycache__",
        "third_party","venv","packages.lock","coverage","credentials","secrets","private"
    ]

    static func eligible(_ url: URL, explicit: Bool) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard !name.hasPrefix("."), !ignored.contains(name),
              !["secret", "token", "password", "credential", "private_key"].contains(where: name.contains),
              !name.hasSuffix(".min.js"), !name.hasSuffix(".min.css") else { return false }
        return extensions.contains(url.pathExtension.lowercased()) ||
               ["license","readme","changelog","makefile"].contains(name) || (explicit && url.pathExtension.isEmpty)
    }

    private static func load(_ url: URL, name: String) throws -> Item {
        guard url.isFileURL, name.utf8.count <= 1_024, !name.contains("\0"),
              url.standardizedFileURL.resolvingSymlinksInPath().path == url.standardizedFileURL.path else {
            throw DaymarkError("Choose a regular local file without symbolic links.")
        }
        let fd = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard fd >= 0 else { throw DaymarkError("The selected file is unavailable.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...2_000_000).contains(info.st_size),
              let data = try handle.read(upToCount: 2_000_001), data.count == info.st_size,
              let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              MemoryScreen.allowed(name), MemoryScreen.allowed(text) else {
            throw DaymarkError("Check for credentials, file changes or non-text content. Select a UTF-8 file of at most 2 MB.")
        }
        return Item(id: UUID(), name: name, text: text, digest: MemoryKey.digest(data), original: url)
    }

    public init(urls: [URL]) throws {
        let files = FileManager.default
        var pending = [Item]()
        var inspected = 0, skipped = 0, size = 0
        var limit = false
        var seen = Set<String>()
        func visit(_ file: URL, _ name: String, explicit: Bool) throws {
            try Task.checkCancellation()
            inspected += 1
            guard inspected <= 4_000, pending.count < Self.fileLimit, size < Self.byteLimit else { limit = true; return }
            guard Self.eligible(file, explicit: explicit),
                  let row = try? Self.load(file, name: name), seen.insert(row.digest).inserted else { skipped += 1; return }
            guard size + row.bytes <= Self.byteLimit else { skipped += 1; limit = true; return }
            size += row.bytes
            pending.append(row)
        }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .isPackageKey]
        for given in urls {
            if limit { break }
            guard given.isFileURL else { skipped += 1; continue }
            let info = try given.resourceValues(forKeys: keys)
            guard info.isSymbolicLink != true, info.isPackage != true else { skipped += 1; continue }
            let root = given.standardizedFileURL.resolvingSymlinksInPath()
            if info.isRegularFile == true {
                try visit(root, root.lastPathComponent, explicit: true)
                continue
            }
            guard info.isDirectory == true, !root.lastPathComponent.hasPrefix("."),
                  let listing = files.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                 options: [.skipsPackageDescendants, .skipsHiddenFiles]) else {
                skipped += 1
                continue
            }
            for case let file as URL in listing {
                try Task.checkCancellation()
                if limit { break }
                if listing.level > 16 { listing.skipDescendants(); skipped += 1; continue }
                guard let info = try? file.resourceValues(forKeys: keys), info.isSymbolicLink != true, info.isPackage != true else {
                    listing.skipDescendants()
                    skipped += 1
                    continue
                }
                if info.isDirectory == true {
                    if Self.ignored.contains(file.lastPathComponent.lowercased()) { listing.skipDescendants(); skipped += 1 }
                    continue
                }
                let normalized = file.standardizedFileURL
                guard info.isRegularFile == true, normalized.path.hasPrefix(root.path + "/") else { skipped += 1; continue }
                let relative = root.lastPathComponent + String(normalized.path.dropFirst(root.path.count))
                try visit(normalized, relative, explicit: false)
            }
        }
        self.items = pending.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.skipped = skipped
        self.inspected = inspected
        self.stoppedAtLimit = limit
    }

    fileprivate func checked(_ selected: Set<UUID>) throws -> [Item] {
        let values = items.filter { selected.contains($0.id) }
        guard !values.isEmpty, values.count == selected.count else { throw DaymarkError("Choose at least one file from this preview.") }
        for item in values {
            try Task.checkCancellation()
            let live = try Self.load(item.original, name: item.name)
            guard live.digest == item.digest else {
                throw DaymarkError("A selected document changed. Review the files again.")
            }
        }
        return values
    }
}

extension MemoryService {
    @discardableResult
    public func importDocuments(_ plan: MemoryImport, selected: Set<UUID>, project: UUID? = nil,
                                replacing previous: MemoryFile? = nil) throws -> [MemoryFile] {
        try requireDesktop()
        let items = try plan.checked(selected)
        return try database.transaction {
            let scope = try MemoryScope(database, access: access)
            guard scope.providers.contains(.documents) else { throw DaymarkError("Enable Imported files in Memory first.") }
            if let project {
                guard scope.providers.contains(.projects),
                      !scope.policy.exclusions.contains(.init(kind: Project.kind, id: project)),
                      try database.get(Project.self, id: project) != nil else {
                    throw DaymarkError("Choose a project that Memory can use.")
                }
            }
            if let previous {
                guard items.count == 1, previous.projectID == project,
                      try database.get(MemoryFile.self, id: previous.id) == previous else {
                    throw DaymarkError("Choose one replacement for the original document in the same project.")
                }
            }
            var result = [MemoryFile]()
            var existing = Set<String>()
            try database.memoryQuery("SELECT json FROM records WHERE kind=?", [MemoryFile.kind]) { row in
                let file = try Database.decoder().decode(MemoryFile.self, from: memoryData(row))
                if file.projectID == project, file.id != previous?.id { existing.insert(MemoryKey.fingerprint(file.text)) }
            }
            for item in items where existing.insert(item.digest).inserted {
                try Task.checkCancellation()
                let document = try MemoryFile(id: previous?.id ?? UUID(), name: item.name, text: item.text, projectID: project)
                if let previous { try MemoryCollectionLink.detach(previous.id, in: database) }
                try database.save(document)
                result.append(document)
            }
            return result
        }
    }

    public func remove(_ file: MemoryFile) throws {
        try requireDesktop()
        try database.transaction {
            _ = try MemoryScope(database, access: access)
            guard try database.get(MemoryFile.self, id: file.id) == file else {
                throw DaymarkError("This document changed. Check the current copy first.")
            }
            try MemoryCollectionLink.detach(file.id, in: database)
            try database.delete(MemoryFile.self, id: file.id)
        }
        _ = try synchronize()
    }
}
