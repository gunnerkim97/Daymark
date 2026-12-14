import Foundation

/// A user-defined scope shared by every checkout and branch of one repository.
/// No path in this record is resolved, watched or opened.
public struct FileClaimBoard: Record {
    public static let kind = "fileClaimBoard"
    public let id: UUID
    public internal(set) var name: String
    public internal(set) var sharesCounts: Bool
    public internal(set) var revision: UUID
    public internal(set) var slots: [FileClaimSlot]

    init(name: String, sharesCounts: Bool) throws {
        try Self.validateName(name)
        self.id = UUID()
        self.name = name
        self.sharesCounts = sharesCounts
        self.revision = UUID()
        self.slots = []
    }

    public func slot(_ runID: UUID) -> FileClaimSlot? {
        slots.first { $0.id == runID }
    }

    static func validateName(_ value: String) throws {
        guard value.count <= 80, value.utf8.count <= 320, FileClaimPath.isLabel(value),
              !FileClaimPath.key(value).contains(where: { "/\\:".contains($0) }) else {
            throw DaymarkError("Use a short repository name, up to 80 characters. Leave out folders, slashes and colons.")
        }
    }

    func validate() throws {
        try Self.validateName(name)
        guard slots.count <= 64, Set(slots.map(\.id)).count == slots.count else {
            throw DaymarkError("Keep one entry per run and up to 64 runs in a repository.")
        }
        var files = [String]()
        for slot in slots {
            try slot.held?.validate()
            try slot.waiting?.validate()
            files += slot.held?.paths ?? []
        }
        try FileClaimPath.checkDistinct(files)
    }
}

/// Bind every slot to a run, including its original task and start identity.
/// No title, prompt, response or task content is copied into the board.
public struct FileClaimWorker: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let provider: AgentProvider
    public let createdAt: Date
    public let taskID: UUID?

    public init(_ run: AgentRun) {
        id = run.id
        provider = run.provider
        createdAt = FileClaimPlan.instant(run.createdAt)
        taskID = run.taskID
    }

    public static func eligible(_ run: AgentRun) -> Bool {
        !run.status.isTerminal && run.diaryAssist != true && run.memoryExtraction != true && run.maskedDraft != true
    }

    public func matches(_ run: AgentRun?) -> Bool {
        guard let run else { return false }
        return self == FileClaimWorker(run) && Self.eligible(run)
    }
}

public struct FileClaimSlot: Codable, Identifiable, Equatable, Sendable {
    public let worker: FileClaimWorker
    public var id: UUID { worker.id }
    public internal(set) var revision = UUID()
    public internal(set) var held: FileClaimPlan?
    public internal(set) var waiting: FileClaimPlan?
    var verifier: Data?
    public var hasGrant: Bool { verifier != nil }

    init(worker: FileClaimWorker) { self.worker = worker }
}

public struct FileClaimPlan: Codable, Equatable, Sendable {
    public let purpose: String
    public let paths: [String]
    public let confirmedAt: Date

    public init(purpose: String, paths: [String], now: Date = Date()) throws {
        self.purpose = purpose
        self.paths = paths
        self.confirmedAt = Self.instant(now)
        try validate()
    }

    public static func == (left: Self, right: Self) -> Bool {
        left.confirmedAt == right.confirmedAt && left.purpose == right.purpose &&
            left.paths.elementsEqual(right.paths) { $0.utf8.elementsEqual($1.utf8) }
    }

    /// Accept one final line break. Keep interior blank lines for validation.
    /// Never trim or split a filename containing spaces or commas.
    public static func lines(_ text: String) -> [String] {
        var values = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if values.last == "" { values.removeLast() }
        return values
    }

    static func instant(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    func validate() throws {
        guard purpose.count <= 180, purpose.utf8.count <= 720, FileClaimPath.isLabel(purpose) else {
            throw DaymarkError("Describe the change in one line of up to 180 characters. Remove spaces at either end.")
        }
        guard (1...64).contains(paths.count) else { throw DaymarkError("Enter between 1 and 64 relative file paths.") }
        for (offset, path) in paths.enumerated() {
            guard FileClaimPath.valid(path) else {
                throw DaymarkError("Check file \(offset + 1). Use an exact relative path up to 512 bytes. Remove empty or dot components, outer spaces, colons, backslashes and wildcards.")
            }
        }
        try FileClaimPath.checkDistinct(paths)
    }
}

enum FileClaimPath {
    // Canonical Swift String equality would hide differently spelled Unicode.
    static func key(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }

    static func isLabel(_ value: String) -> Bool {
        !value.isEmpty && value.trimmingCharacters(in: .whitespacesAndNewlines) == value &&
        !value.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ||
            $0.properties.isDefaultIgnorableCodePoint || $0.properties.generalCategory == .format
        }
    }

    static func valid(_ path: String) -> Bool {
        guard path.utf8.count <= 512, isLabel(path) else { return false }
        let folded = key(path)
        let parts = folded.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).count,
              !folded.hasPrefix("~"), folded.rangeOfCharacter(from: CharacterSet(charactersIn: "\\:*?")) == nil else {
            return false
        }
        return parts.allSatisfy { isLabel($0) && $0 != "." && $0 != ".." }
    }

    static func checkDistinct(_ paths: [String]) throws {
        let keys = paths.map(key)
        let all = Set(keys)
        guard all.count == paths.count else {
            throw DaymarkError("A path appears twice or differs only in case or Unicode. Use one exact spelling.")
        }
        guard !keys.contains(where: { ancestors(of: $0).contains(where: all.contains) }) else {
            throw DaymarkError("A path is listed as both a file and a folder. Enter files only.")
        }
    }

    static func ancestors(of key: String) -> [String] {
        let scalars = key.unicodeScalars
        return scalars.indices.compactMap { scalars[$0] == "/" ? String(scalars[..<$0]) : nil }
    }
}
