import Foundation
import CryptoKit

/// Integer millisecond offsets from the start of one immutable recording.
/// An absent end is a point marker. Intervals are half-open.
public struct ListeningSpan: Codable, Equatable, Sendable {
    public let start: Int
    public let end: Int?
    public init(_ start: Int, _ end: Int? = nil) {
        self.start = start
        self.end = end
    }

    public func check(duration: Int) throws {
        guard start >= 0, start < duration, end.map({ $0 > start && $0 <= duration }) ?? true else {
            throw DaymarkError("Start inside the recording. An end must be later, up to the recording’s length.")
        }
    }

    public static func time(_ ms: Int, exact: Bool = false) -> String {
        let safe = min(ListeningRecording.limit, max(0, ms))
        let seconds = safe / 1000
        let hours = seconds / 3600
        let prefix = hours > 0 ? String(format: "%02d:", hours) : ""
        let clock = String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
        return prefix + clock + (exact ? String(format: ".%03d", safe % 1000) : "")
    }

    public var label: String {
        let fine = start % 1000 != 0 || (end ?? 0) % 1000 != 0
        return Self.time(start, exact: fine) + (end.map { " – " + Self.time($0, exact: fine) } ?? "")
    }

    public static func milliseconds(_ text: String, strict: Bool = false) -> Int? {
        // WebVTT requires mm:ss.ttt, with at least two digits if hours appear.
        // A person typing into the editor may omit fractions or trailing zeroes.
        func digits(_ field: Substring, _ width: ClosedRange<Int>) -> Int? {
            guard width.contains(field.utf8.count), field.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(field)
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || (!strict && parts.count == 1) else { return nil }
        let clock = parts[0].split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(clock.count), let mm = digits(clock[clock.count-2], strict ? 2...2 : 1...2),
              let ss = digits(clock[clock.count-1], 2...2), mm < 60, ss < 60 else { return nil }
        var total = (mm * 60 + ss) * 1000
        if clock.count == 3 {
            guard let hh = digits(clock[0], (strict ? 2 : 1)...6) else { return nil }
            total += hh * 3_600_000
        }
        if parts.count == 2 {
            guard let ms = digits(parts[1], strict ? 3...3 : 1...3) else { return nil }
            total += ms * [0, 100, 10, 1][parts[1].utf8.count]
        }
        return total
    }
}

public struct ListeningClip: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var note: String
    public var span: ListeningSpan
    /// Snapshot of exactly one displayed subtitle, independent of later imports.
    public let quote: String?
    public var reviewed = false
    public var taskID: UUID?
    public internal(set) var sourceID: UUID?

    public init(title: String, span: ListeningSpan, note: String = "") {
        self.id = UUID()
        self.title = title
        self.note = note
        self.span = span
        self.quote = nil
    }

    public init(quoting cue: ListeningCue, title: String, note: String = "") {
        id = UUID()
        self.title = title
        self.note = note
        self.span = cue.span
        self.quote = cue.text
    }

    public func check(duration: Int) throws {
        try span.check(duration: duration)
        try ListeningRecording.checkTitle(title)
        guard note.utf8.count <= 16_384, !note.contains("\0") else {
            throw DaymarkError("Keep clip notes under 16 KB of plain text.")
        }
        if let quote {
            guard span.end != nil, !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  quote.utf8.count <= ListeningCue.byteLimit, !quote.contains("\0") else {
                throw DaymarkError("A quote needs a timed caption.")
            }
        } else if sourceID != nil { throw DaymarkError("Only a quote can have a saved source.") }
    }
}

/// Only this value travels through Workspace JSON and selective recovery.
/// Neither the local file reference, peak data nor full transcript belongs here.
public struct ListeningRecording: Record {
    public static let kind = "listeningRecording"
    public static let limit = 6 * 60 * 60 * 1000
    public let id: UUID
    public var title: String
    public let duration: Int
    let matchCode: String
    public private(set) var clips: [ListeningClip] = []

    public init(title: String, duration: Int, sha256: String) {
        id = UUID()
        self.title = title
        self.duration = duration
        matchCode = Self.code(id, digest: sha256)
    }

    /// Portable records need to check a new selection without carrying the
    /// original file path or a common file digest across unrelated imports.
    private static func code(_ id: UUID, digest: String) -> String {
        let challenge = Data(("daymark.listening.v1/" + id.uuidString).utf8)
        let key = SymmetricKey(data: Data(digest.utf8))
        return HMAC<SHA256>.authenticationCode(for: challenge, using: key)
            .map { String(format: "%02x", $0) }.joined()
    }

    func matches(_ digest: String) -> Bool {
        Self.code(id, digest: digest) == matchCode
    }

    public var open: [ListeningClip] { clips.filter { !$0.reviewed } }

    static func checkTitle(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.count <= 160, value.utf8.count <= 2048,
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !value.contains(where: \.isNewline) else {
            throw DaymarkError("Use a single line of 1 to 160 characters for the title.")
        }
    }

    public func validate() throws {
        try Self.checkTitle(title)
        guard (1...Self.limit).contains(duration), matchCode.utf8.count == 64,
              matchCode.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw DaymarkError("Check the recording’s length and fingerprint.")
        }
        guard clips.count <= 500, Set(clips.map(\.id)).count == clips.count else {
            throw DaymarkError("Keep up to 500 distinct clips in each recording.")
        }
        var previous = 0
        for clip in clips {
            try clip.check(duration: duration)
            guard clip.span.start >= previous else { throw DaymarkError("Clip times are out of order.") }
            previous = clip.span.start
        }
    }

    public func saving(_ clip: ListeningClip) throws -> Self {
        var copy = self
        if let i = clips.firstIndex(where: { $0.id == clip.id }) {
            let old = clips[i]
            guard old.quote == clip.quote, old.quote == nil || old.span == clip.span else {
                throw DaymarkError("Preserve a quote’s original time. Save a new quote to change the excerpt.")
            }
            copy.clips[i] = clip
        } else { copy.clips.append(clip) }
        copy.clips.sort { $0.span.start < $1.span.start }
        try copy.validate()
        return copy
    }

    public func removing(_ clip: ListeningClip) -> Self {
        var copy = self
        copy.clips.removeAll { $0 == clip }
        return copy
    }
}
