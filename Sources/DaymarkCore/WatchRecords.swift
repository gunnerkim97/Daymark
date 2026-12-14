import CryptoKit
import Darwin
import Foundation

/// The board and tools read this small index. Source text, note names, quoted
/// passages and file paths are never stored here. Files use their initial basename.
public struct WatchEntry: Record {
    public static let kind = "watchEntry"
    public static let versionLimit = 24
    public static let linkLimit = 24
    public let id: UUID
    public internal(set) var revision: UUID
    public let noteID: UUID?
    public let fileName: String?
    public internal(set) var taskIDs: [UUID]
    public internal(set) var taskAnchors: [UUID: WatchTaskAnchor]?
    public internal(set) var versions: [WatchVersion]

    public var pending: Int { versions.reduce(0) { $0 + $1.pending } }
    public var nextVersion: WatchVersion? { versions.first { $0.pending > 0 } ?? versions.last }
    public var nextDate: Date { nextVersion?.date ?? .distantPast }
}

public struct WatchVersion: Codable, Sendable, Equatable, Identifiable {
    /// Same UUID as the immutable copy, even when text returns to an earlier value.
    public let id: UUID
    public let checksum: String
    public let date: Date
    public let count: Int
    public internal(set) var decisions: [Int: WatchReview]
    public var pending: Int { count - decisions.values.filter(\.reviewed).count }
    public var nextIndex: Int? { (0..<count).first { decisions[$0]?.reviewed != true } }
}

public struct WatchReview: Codable, Sendable, Equatable {
    public let reviewed: Bool
    public let taskID: UUID?
}

/// Revisions carry only the selected text and the fingerprints needed to
/// distinguish links in Research, Decisions and passage-based tools. Do not
/// persist note tags, comments, answers, task names or source URLs.
public struct WatchCopy: Record {
    public static let kind = "watchCopy"
    public let id: UUID
    public let entryID: UUID
    public let previousID: UUID?
    public let capture: WatchCapture
    public let changes: [WatchChange]

    func checksum() throws -> String { WatchCapture.hash(try Database.encoder().encode(self)) }
}

public struct WatchCapture: Codable, Sendable, Equatable {
    public static let byteLimit = 256 * 1024
    public let noteID: UUID?
    public let title: String
    public let body: String
    public let bodyHash: String
    let addressHash: String?
    let decisionHash: String?
    let bibliographyHash: String?
    let noteRevision: String?

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    init(note: Note) throws {
        noteID = note.id
        title = note.title
        body = note.body
        bodyHash = Self.hash(Data(body.utf8))
        addressHash = Self.hash(Data((note.sourceURL ?? "").utf8))
        decisionHash = DecisionRecord.Source(note).fingerprint
        bibliographyHash = ResearchBibliography.fingerprint(note)
        noteRevision = try RecallCitation.version(note)
        try check()
    }

    private init(fileName: String, data: Data) throws {
        // Foundation’s data initializer strips a leading UTF-8 BOM.
        // Validate without translation so the displayed hash matches the file.
        let text = String(decoding: data, as: UTF8.self)
        guard text.utf8.elementsEqual(data) else {
            throw DaymarkError("Save a copy in UTF-8 first. Daymark keeps the exact bytes you select.")
        }
        noteID = nil
        title = fileName
        body = text
        bodyHash = Self.hash(data)
        addressHash = nil
        decisionHash = nil
        bibliographyHash = nil
        noteRevision = nil
        try check()
    }

    func check() throws {
        guard body.utf8.count <= Self.byteLimit, title.utf8.count <= 2_048,
              !title.contains(where: \.isNewline),
              MemoryScreen.allowed(title), MemoryScreen.allowed(body) else {
            throw DaymarkError("Choose plain text up to 256 KiB with a short title. Check for credentials or null characters.")
        }
    }

    /// Explicit selection only. The caller holds the URL in memory until
    /// confirmation. Refuse aliases, links, cloud placeholders and remote volumes.
    static func read(_ file: URL) throws -> Self {
        let error = DaymarkError("Choose a local UTF-8 .txt, .md or .markdown file up to 256 KiB. Use the file itself, without aliases or links.")
        guard file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost",
              ["txt", "md", "markdown"].contains(file.pathExtension.lowercased()),
              !file.lastPathComponent.hasPrefix("."),
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                  .volumeIsLocalKey, .isAliasFileKey, .isUbiquitousItemKey]),
              info.isRegularFile == true, info.volumeIsLocal == true, info.isSymbolicLink != true,
              info.isAliasFile != true, info.isUbiquitousItem != true,
              file.standardizedFileURL.resolvingSymlinksInPath().path == file.standardizedFileURL.path else { throw error }
        let descriptor = file.withUnsafeFileSystemRepresentation {
            $0.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else { throw error }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var before = stat(), after = stat()
        guard fstat(descriptor, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              (0...Self.byteLimit).contains(Int(before.st_size)) else { throw error }
        let data: Data
        do { data = try handle.read(upToCount: Self.byteLimit + 1) ?? Data() }
        catch { throw DaymarkError("The file could not be read. Select an available local copy.") }
        guard data.count == before.st_size, fstat(descriptor, &after) == 0, after.st_size == before.st_size,
              after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec else {
            throw DaymarkError("The file changed as Daymark read it. Choose it again.")
        }
        return try Self(fileName: file.lastPathComponent, data: data)
    }
}

/// One deliberate input. File URLs never cross the persistence boundary.
public enum WatchInput: Sendable {
    case file(URL)
    case library(UUID)
}

public struct WatchPreview: Sendable {
    public let existing: WatchEntry?
    public let copy: WatchCopy
    public let previous: WatchCapture?
    public let beforeLines: [WatchLine]
    public let afterLines: [WatchLine]
    public let noCommonLines: Bool
    public var lines: Int { afterLines.count }
    let input: WatchInput

    public var identical: Bool { existing != nil && copy.changes.isEmpty }
}

public struct WatchSession: Sendable {
    public let entry: WatchEntry
    public let position: Int
    public let before: WatchCapture?
    public let after: WatchCapture
    public let oldLines: [WatchLine]
    public let newLines: [WatchLine]
    public let changes: [WatchChange]
    public let drifted: Bool
    let observedRevision: String?
    let previousChanges: [WatchChange]
    public var version: WatchVersion { entry.versions[position] }
    // Full histories stay reviewable. A new watch is required for future text.
    public var requiresComparison: Bool { drifted && entry.versions.count < WatchEntry.versionLimit }
}

/// A deliberate link to a line of an immutable copy. No task or line text
/// is duplicated here. A line number is one-based, as displayed to the user.
public struct WatchTaskAnchor: Codable, Sendable, Equatable {
    public let versionID: UUID
    public let number: Int

    public init(version: WatchVersion, line: WatchLine) {
        versionID = version.id
        number = line.number
    }

    public static func supports(_ line: WatchLine) -> Bool {
        !line.text.allSatisfy(\.isWhitespace) && line.text.count <= 1_200 && line.text.utf16.count <= 4_800
    }
}

public struct WatchTaskDraft: Sendable {
    public var title: String
    public var day: Date?
    public var projectID: UUID?
    public init(title: String, day: Date? = nil, projectID: UUID? = nil) {
        self.title = title
        self.day = day
        self.projectID = projectID
    }
}
