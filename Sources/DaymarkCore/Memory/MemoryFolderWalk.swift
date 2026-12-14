import Darwin
import Foundation

/// One bounded, foreground inspection. A URL exists only in the uncommitted
/// plan. Both traversals use descriptors anchored to the selected directory.
struct MemoryFolderWalk: Sendable {
    struct Entry: Sendable {
        let name: String
        let text: String
        let digest: String
        let stamp: String
    }

    let name: String
    let identity: String
    private(set) var files = [Entry]()
    private(set) var skipped = 0
    private(set) var unavailable = 0
    private(set) var limited = false
    private(set) var inspected = 0
    private var chargedBytes = 0
    /// Prefixes which were present but not eligible. Never show a filtered
    /// name or infer deletion from an unsupported, unreadable or capped scan.
    private var skippedPaths = Set<String>()
    private var inspectedStamps = [String]()
    private let reviewed: Set<String>
    private let temporaryRoot: String
    private let rootStamp: String
    private static let entryLimit = 4_000
    private static let depthLimit = 16

    static var changed: DaymarkError {
        DaymarkError("The folder changed during inspection. Choose it again to compare the current files.")
    }
    static var invalid: DaymarkError {
        DaymarkError("Choose a readable local folder without aliases, hidden names or symbolic links.")
    }

    /// Swift String equality folds canonically equivalent names. A folded
    /// comparison identifies ambiguity only. Matching uses the original bytes.
    static func folded(_ name: String) -> String {
        MemoryKey.fingerprint(name.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")))
    }

    func canReportMissing(_ name: String) -> Bool {
        guard !limited && unavailable == 0 else { return false }
        var prefix = ""
        for part in name.split(separator: "/") {
            prefix += (prefix.isEmpty ? "" : "/") + part
            if skippedPaths.contains(Self.folded(prefix)) { return false }
        }
        return true
    }

    var revision: String {
        MemoryKey.fingerprint(([identity, String(skipped), String(unavailable), String(limited), String(inspected)]
                               + inspectedStamps).joined(separator: "\n"))
    }

    init(url: URL, matching required: String? = nil, named expected: String? = nil, reviewed: Set<String> = []) throws {
        self.reviewed = reviewed
        try Task.checkCancellation()
        guard url.isFileURL, url.baseURL == nil, url.host?.isEmpty != false,
              url.query == nil, url.fragment == nil, url.user == nil,
              !url.absoluteString.lowercased().contains("%2f"),
              !url.path(percentEncoded: false).utf8.contains(0),
              !url.path(percentEncoded: false).split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              let selected = url.withUnsafeFileSystemRepresentation({ $0.map { String(cString: $0) } }),
              selected.hasPrefix("/"), selected != "/" else { throw Self.invalid }

        // macOS exposes these three system aliases even in temporary URLs.
        // Resolve exactly the built-in prefix without following any supplied
        // symlink, including intermediate directories in a file-panel URL.
        var path = selected
        for alias in ["var", "tmp", "etc"] where selected.hasPrefix("/" + alias + "/") {
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath: "/" + alias)) == "private/" + alias else {
                throw Self.invalid
            }
            path = "/private" + selected
        }
        guard let tail = path.utf8.split(separator: 0x2f).last else { throw Self.invalid }
        let root = String(decoding: tail, as: UTF8.self)
        guard Self.safe(name: root), Self.directory(root) else { throw Self.invalid }
        let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Self.invalid }
        defer { Darwin.close(fd) }
        var state = stat(), volume = statfs()
        guard fstat(fd, &state) == 0, fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
              Self.available(state), (try? Self.usable(url: url, directory: true)) == true else { throw Self.invalid }
        name = root
        temporaryRoot = path
        rootStamp = Self.version(state)
        identity = Self.origin(state, url: url)
        guard required == nil || required == identity else {
            throw DaymarkError("This is a different folder. Reselect the original folder, or start a separate collection.")
        }
        if let expected, !expected.utf8.elementsEqual(name.utf8) {
            throw DaymarkError("The folder name changed. Restore the original spelling to compare these copies.")
        }
        try scan(fd, before: state, parent: url, path: root, level: 1)
    }

    /// A writer can wait behind another client after reading the folder.
    /// Check the chosen names again immediately before commit. O_EVTONLY
    /// reads metadata only and never opens a symlink or follows one en route.
    func checkBeforeCommit(_ stamps: Set<String>) throws {
        let options = O_EVTONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY
        let root = Darwin.open(temporaryRoot, options | O_DIRECTORY)
        guard root >= 0 else { throw Self.changed }
        defer { Darwin.close(root) }
        var state = stat()
        guard fstat(root, &state) == 0, Self.version(state) == rootStamp else { throw Self.changed }
        var checked = 0
        for file in files where stamps.contains(file.stamp) {
            try Task.checkCancellation()
            let relative = String(file.name.dropFirst(name.count + 1))
            let fd = Darwin.openat(root, relative, options)
            guard fd >= 0 else { throw Self.changed }
            defer { Darwin.close(fd) }
            var fresh = stat()
            guard fstat(fd, &fresh) == 0,
                  MemoryKey.fingerprint(file.name + "\n" + Self.version(fresh) + "\n" + file.digest) == file.stamp else {
                throw Self.changed
            }
            checked += 1
        }
        guard checked == stamps.count else { throw Self.changed }
    }

    /// Device numbers can change after a restart or remount. Prefer a
    /// stable volume UUID for long-lived matching. Never store the raw UUID.
    private static func origin(_ value: stat, url: URL) -> String {
        guard let volume = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString,
              let id = UUID(uuidString: volume) else { return identifier(value) }
        return MemoryKey.fingerprint("\(id.uuidString)/\(value.st_ino)/\(value.st_birthtimespec.tv_sec)/\(value.st_birthtimespec.tv_nsec)")
    }

    private static func identifier(_ value: stat) -> String {
        MemoryKey.fingerprint("\(value.st_dev)/\(value.st_ino)/\(value.st_birthtimespec.tv_sec)/\(value.st_birthtimespec.tv_nsec)")
    }

    private static func version(_ value: stat) -> String {
        let date = value.st_mtimespec
        let change = value.st_ctimespec
        return "\(identifier(value))/\(value.st_mode)/\(value.st_flags)/\(value.st_nlink)/\(value.st_size)/" +
            "\(date.tv_sec)/\(date.tv_nsec)/\(change.tv_sec)/\(change.tv_nsec)"
    }

    private static func available(_ state: stat) -> Bool {
        state.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0
    }

    private static func safe(name: String) -> Bool {
        let lower = name.lowercased()
        // A leading combining mark can join the preceding slash into the
        // same Swift Character, changing the displayed path boundaries.
        let scalars = name.unicodeScalars
        guard !name.isEmpty, ("/" + name).first == "/", scalars.first != ".",
              !scalars.contains("/"), !scalars.contains("\\"), !scalars.contains(":"), name.utf8.count <= 1_024,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              MemoryScreen.allowed(name), MemoryExtraction.safeText(name),
              !name.contains(where: { $0.isNewline || $0 == "\t" }) else { return false }
        return !["secret", "token", "password", "credential", "private_key"].contains(where: lower.contains)
    }

    private static func directory(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !MemoryImport.ignored.contains(lower) else { return false }
        return ![".app", ".bundle", ".framework", ".pkg", ".rtfd", ".xcodeproj", ".xcworkspace", ".photoslibrary",
                 ".playground", ".pages", ".numbers", ".key", ".plugin", ".kext", ".appex"].contains(where: lower.hasSuffix)
    }

    static func acceptableText(_ text: String) -> Bool {
        // Preserve a UTF-8 signature for exact comparisons. Hide no other
        // format or direction changes from a person reviewing source code.
        let content = text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text
        return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            MemoryScreen.allowed(text) && MemoryExtraction.safeText(content)
    }

    static func validSavedName(_ value: String) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (2...(depthLimit + 1)).contains(parts.count), value.utf8.count <= 1_024,
              parts.allSatisfy({ safe(name: $0) }), parts.dropLast().allSatisfy(directory) else { return false }
        return MemoryImport.eligible(URL(fileURLWithPath: "/" + value, isDirectory: false), explicit: false)
    }

    /// Capture Finder package and alias metadata only. Content reads never
    /// use these URLs. They use openat with O_NOFOLLOW on the verified parent.
    private static func usable(url: URL, directory: Bool) throws -> Bool {
        let flags = try url.resourceValues(forKeys: [.isAliasFileKey, .isHiddenKey, .isPackageKey,
                                                     .isUbiquitousItemKey, .isSymbolicLinkKey])
        guard flags.isUbiquitousItem != true else { throw Self.invalid }
        return flags.isSymbolicLink != true && flags.isAliasFile != true && flags.isHidden != true &&
            (!directory || flags.isPackage != true)
    }

    private mutating func skip(_ path: String, unreadable: Bool = false) {
        skipped += 1
        if unreadable { unavailable += 1 }
        skippedPaths.insert(Self.folded(path))
    }

    private mutating func children(_ fd: Int32) throws -> [String] {
        let duplicate = fcntl(fd, F_DUPFD_CLOEXEC, 0)
        guard duplicate >= 0 else { throw Self.invalid }
        guard let directory = fdopendir(duplicate) else { Darwin.close(duplicate); throw Self.invalid }
        defer { closedir(directory) }
        var names = [String]()
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { unavailable += 1 }
                break
            }
            var value = entry.pointee
            let n = Int(value.d_namlen)
            guard n > 0, n <= MemoryLayout.size(ofValue: value.d_name) else { throw Self.changed }
            let data = withUnsafeBytes(of: &value.d_name) { Data($0.prefix(n)) }
            if data == Data(".".utf8) || data == Data("..".utf8) { continue }
            guard inspected < Self.entryLimit else { limited = true; break }
            inspected += 1
            let name = String(decoding: data, as: UTF8.self)
            guard name.utf8.elementsEqual(data), !name.utf8.contains(0), !name.contains("/") else {
                skipped += 1
                unavailable += 1
                continue
            }
            names.append(name)
        }
        return names.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    private mutating func scan(_ fd: Int32, before: stat, parent: URL, path: String, level: Int) throws {
        try Task.checkCancellation()
        inspectedStamps.append(MemoryKey.fingerprint(path + "\n" + Self.version(before)))
        let names = try children(fd)
        for component in names {
            try Task.checkCancellation()
            let item = path + "/" + component
            guard item.utf8.count <= 1_024 else { skip(item); limited = true; continue }
            guard Self.safe(name: component), MemoryScreen.allowed(item) else {
                skip(item)
                continue
            }
            var info = stat()
            guard fstatat(fd, component, &info, AT_SYMLINK_NOFOLLOW) == 0 else { skip(item, unreadable: true); continue }
            let folder = info.st_mode & S_IFMT == S_IFDIR
            let file = info.st_mode & S_IFMT == S_IFREG
            guard (folder || file), info.st_dev == before.st_dev else { skip(item); continue }
            let url = parent.appendingPathComponent(component, isDirectory: folder)
            guard folder ? Self.directory(component) : MemoryImport.eligible(url, explicit: false) else {
                skip(item)
                continue
            }
            guard Self.available(info) else {
                skip(item, unreadable: info.st_flags & UInt32(SF_DATALESS) != 0)
                continue
            }
            do {
                guard try Self.usable(url: url, directory: folder) else { skip(item); continue }
            } catch {
                skip(item, unreadable: true)
                continue
            }
            if folder {
                guard level < Self.depthLimit, inspected < Self.entryLimit else { skip(item); limited = true; continue }
            } else {
                guard info.st_nlink == 1, info.st_size > 0 else { skip(item); continue }
                guard info.st_size <= 2_000_000, files.count < MemoryImport.fileLimit,
                      chargedBytes + Int(info.st_size) <= MemoryImport.byteLimit else {
                    skip(item)
                    limited = true
                    continue
                }
                chargedBytes += Int(info.st_size)
            }
            let fdChild = Darwin.openat(fd, component, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW | (folder ? O_DIRECTORY : 0))
            guard fdChild >= 0 else { skip(item, unreadable: true); continue }
            defer { Darwin.close(fdChild) }
            var opened = stat()
            guard fstat(fdChild, &opened) == 0, Self.version(info) == Self.version(opened) else { throw Self.changed }
            if folder {
                try scan(fdChild, before: opened, parent: url, path: item, level: level + 1)
            } else {
                let handle = FileHandle(fileDescriptor: fdChild, closeOnDealloc: false)
                guard let bytes = try? handle.read(upToCount: Int(info.st_size) + 1), bytes.count == info.st_size else {
                    skip(item, unreadable: true)
                    continue
                }
                var final = stat()
                guard fstat(fdChild, &final) == 0, Self.version(info) == Self.version(final) else { throw Self.changed }
                let digest = MemoryKey.digest(bytes)
                let stamp = MemoryKey.fingerprint(item + "\n" + Self.version(final) + "\n" + digest)
                // The second pass still reads and hashes every byte. Skip a
                // repeated credential scan only for an identical path, file
                // identity, stat stamp and SHA-256 reviewed in this plan.
                let text = String(decoding: bytes, as: UTF8.self)
                guard text.utf8.elementsEqual(bytes), reviewed.contains(stamp) || Self.acceptableText(text) else {
                    skip(item)
                    continue
                }
                inspectedStamps.append(stamp)
                files.append(Entry(name: item, text: text, digest: digest, stamp: stamp))
            }
        }
        var final = stat()
        guard fstat(fd, &final) == 0, Self.version(before) == Self.version(final) else { throw Self.changed }
    }
}
