import Foundation

public struct ListeningCue: Codable, Identifiable, Sendable, Equatable {
    public static let byteLimit = 16_384
    public let id: Int
    public let start: Int
    public let end: Int
    public let text: String
    public var span: ListeningSpan { ListeningSpan(start, end) }
}

public struct ListeningCaptions: Record {
    public static let kind = "listeningCaptions"
    public static let byteLimit = 2 * 1024 * 1024
    public let id: UUID
    public private(set) var revision: UUID
    public let cues: [ListeningCue]
    public private(set) var shared: Grant?

    /// The only tool-readable captions are these explicitly previewed,
    /// complete cues. A replacement or revocation invalidates the old ID.
    public struct Grant: Codable, Equatable, Sendable {
        public let id: UUID
        public let span: ListeningSpan
    }

    public func preview(_ span: ListeningSpan, duration: Int) throws -> [ListeningCue] {
        try span.check(duration: duration)
        guard let end = span.end, end - span.start <= 120_000 else {
            throw DaymarkError("Select up to two minutes, with both a start and an end.")
        }
        let included = cues.filter { $0.start >= span.start && $0.end <= end }
        guard !included.isEmpty else { throw DaymarkError("Include at least one complete caption.") }
        guard included.count <= 100, included.reduce(0, { $0 + $1.text.utf8.count }) <= 65_536 else {
            throw DaymarkError("Choose a shorter passage of up to 100 captions and 64 KB.")
        }
        return included
    }

    public func sharing(_ span: ListeningSpan?, duration: Int) throws -> Self {
        var copy = self
        if let span {
            _ = try preview(span, duration: duration)
            copy.shared = Grant(id: UUID(), span: span)
        } else { copy.shared = nil }
        copy.revision = UUID()
        return copy
    }

    public func sharedCues(grant: UUID, duration: Int) throws -> [ListeningCue] {
        guard let shared, shared.id == grant else {
            throw DaymarkError("There is no matching shared excerpt. Review caption access in Listening.")
        }
        return try preview(shared.span, duration: duration)
    }

    /// Parse a strict timing subset, rejecting the entire replacement on any
    /// malformed cue. Payloads become plain text. Never interpret HTML or CSS.
    public init(recording: ListeningRecording, vtt: Data) throws {
        guard vtt.count <= Self.byteLimit, let raw = String(data: vtt, encoding: .utf8), !raw.contains("\0") else {
            throw DaymarkError("Choose UTF-8 WebVTT captions up to 2 MB.")
        }
        let text = (raw.hasPrefix("\u{feff}") ? String(raw.dropFirst()) : raw)
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first, first == "WEBVTT" || first.hasPrefix("WEBVTT ") || first.hasPrefix("WEBVTT\t"),
              !first.contains("-->"), lines.count >= 2, lines[1].trimmingCharacters(in: .whitespaces).isEmpty else {
            throw DaymarkError("Use a WEBVTT header followed by a blank line.")
        }
        var result = [ListeningCue]()
        var i = 2
        while i < lines.count {
            try Task.checkCancellation()
            let begin = i
            while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
            let block = lines[begin..<i]
            i += 1
            guard let top = block.first else { continue }
            if !block.contains(where: { $0.contains("-->") }),
               top == "NOTE" || top.hasPrefix("NOTE ") || top.hasPrefix("NOTE\t") || top == "STYLE" || top == "REGION" {
                continue
            }
            let row = top.contains("-->") ? begin : begin + 1
            let failure = DaymarkError("Check WebVTT line \(begin + 1). Use ordered times within the audio and include caption text.")
            guard row + 1 < block.endIndex else { throw failure }
            let fields = lines[row].split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count >= 3, fields[1] == "-->", !fields.dropFirst(3).contains(where: { $0.contains("-->") }),
                  let start = ListeningSpan.milliseconds(String(fields[0]), strict: true),
                  let end = ListeningSpan.milliseconds(String(fields[2]), strict: true),
                  start >= (result.last?.start ?? 0), end > start, end <= recording.duration else { throw failure }
            let payload = block[(row + 1)...].joined(separator: "\n")
            guard !payload.contains("-->"), payload.utf8.count <= ListeningCue.byteLimit else { throw failure }
            let value = Self.plain(payload)
            guard !value.isEmpty, value.utf8.count <= ListeningCue.byteLimit else { throw failure }
            guard result.count < 20_000 else { throw DaymarkError("Use up to 20,000 caption cues.") }
            result.append(ListeningCue(id: result.count, start: start, end: end, text: value))
        }
        guard !result.isEmpty else { throw DaymarkError("This file has no timed captions.") }
        self.id = recording.id
        revision = UUID()
        cues = result
    }

    private static func plain(_ value: String) -> String {
        var text = value.replacingOccurrences(of: #"<v(?:\.[^\s>]*)?\s+([^>]+)>"#, with: "$1: ", options: .regularExpression)
            .replacingOccurrences(of: #"</?(?:b|i|u|ruby|rt|c|lang|v)(?:[.\s][^>]*)?>|<[0-9:.]+>"#, with: "", options: .regularExpression)
        for (entity, literal) in [("&gt;", ">"), ("&lt;", "<"), ("&nbsp;", " "), ("&lrm;", "\u{200e}"),
                                  ("&rlm;", "\u{200f}"), ("&quot;", "\""), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: literal)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A prefix of furthest end times preserves overlapping speech. Typical
/// playhead updates do one binary search and examine just the nearest cue.
public struct ListeningTimeline: Sendable {
    private let ends: [Int]
    public let captions: ListeningCaptions
    public init(_ captions: ListeningCaptions) {
        self.captions = captions
        var furthest = 0
        ends = captions.cues.map { furthest = max(furthest, $0.end); return furthest }
    }
    public func active(at ms: Int) -> [Int] {
        var lo = 0, hi = ends.count
        let cues = captions.cues
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= ms { lo = mid + 1 } else { hi = mid }
        }
        var result = [Int]()
        while lo > 0, ends[lo - 1] > ms {
            lo -= 1
            if cues[lo].end > ms { result.append(cues[lo].id) }
        }
        return result
    }
}
