import Foundation

/// The editor and the tools accept the same small plain-text format. Unknown
/// prose remains a cue title. Explicit timing syntax must parse or report its line.
public enum ShowOutline {
    public static func clock(_ raw: String, allowTomorrow: Bool = true) throws -> Int {
        let tomorrow = allowTomorrow && raw.hasSuffix("+1")
        let fields = (tomorrow ? String(raw.dropLast(2)) : raw).split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 2, (1...2).contains(fields[0].count), fields[1].count == 2,
              fields.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let h = Int(fields[0]), let m = Int(fields[1]), (0..<24).contains(h), (0..<60).contains(m) else {
            throw DaymarkError(allowTomorrow ? "Use HH:mm or HH:mm+1 for the following day." : "Use 24-hour HH:mm.")
        }
        return h * 60 + m + (tomorrow ? 1440 : 0)
    }

    public static func duration(_ value: String) throws -> Int {
        let fields = value.split(separator: ":", omittingEmptySubsequences: false)
        let error = DaymarkError("Use minutes or m:ss, from 1 second to 12 hours.")
        guard (1...2).contains(fields.count), fields.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let minutes = Int(fields[0]), (0...720).contains(minutes) else { throw error }
        var extra = 0
        if fields.count == 2 {
            guard fields[1].count == 2, let seconds = Int(fields[1]), (0...59).contains(seconds) else { throw error }
            extra = seconds
        }
        guard (1...ShowCue.maximumSeconds).contains(minutes * 60 + extra) else { throw error }
        return minutes * 60 + extra
    }

    /// @19:30 10/5 Questions | Min | Pass the microphone
    public static func parse(_ text: String, defaultSeconds: Int = 300, agenda: Bool = false) throws -> [ShowCue] {
        guard text.utf8.count <= 192_000 else { throw DaymarkError("Paste up to 192 KB of text.") }
        var result = [ShowCue]()
        for (offset, value) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            var raw = value.trimmingCharacters(in: .whitespaces)
            if raw.isEmpty { continue }
            if agenda && raw.first == "#" {
                let heading = raw.drop(while: { $0 == "#" })
                if heading.isEmpty || heading.first?.isWhitespace == true { continue }
            }
            if ["- ", "• ", "* "].contains(String(raw.prefix(2))) {
                raw = String(raw.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            do {
                let cue: ShowCue
                if agenda {
                    // A heading or number in a meeting should never silently set a
                    // fixed start or shorten someone's allocated time.
                    cue = ShowCue(raw.replacingOccurrences(of: "\t", with: " "), seconds: defaultSeconds)
                } else {
                    cue = try parseLine(raw, fallback: defaultSeconds)
                }
                try cue.validate(result.count + 1)
                result.append(cue)
            } catch {
                throw DaymarkError("Line \(offset + 1). \(error.localizedDescription)")
            }
            if result.count > ShowPlan.maximumCues {
                throw DaymarkError("Use at most \(ShowPlan.maximumCues) cues in one running order.")
            }
        }
        guard !result.isEmpty else { throw DaymarkError("Add one cue per line.") }
        return result
    }

    private static func parseLine(_ raw: String, fallback: Int) throws -> ShowCue {
        var rest = raw[...]
        func token() -> String { String(rest.prefix { !$0.isWhitespace && $0 != "|" }) }
        func advance(_ length: Int) {
            rest = rest.dropFirst(length).drop(while: \.isWhitespace)
        }
        var fixed: Int?
        if rest.first == "@" {
            let time = token()
            fixed = try clock(String(time.dropFirst()))
            advance(time.count)
        }
        let length = token()
        var seconds = fallback
        var minimum: Int?
        if length.first?.isNumber == true && length.allSatisfy({ $0.isNumber || ":/".contains($0) }) {
            let fields = length.split(separator: "/", omittingEmptySubsequences: false)
            guard fields.count <= 2 else { throw DaymarkError("Use length/minimum, for example 10/5.") }
            seconds = try duration(String(fields[0]))
            if fields.count == 2 { minimum = try duration(String(fields[1])) }
            advance(length.count)
        }
        let delimiter: Character = rest.contains("\t") ? "\t" : "|"
        let fields = rest.split(separator: delimiter, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count <= 3 else { throw DaymarkError("Use title, speaker and notes separated by tabs or |.") }
        return ShowCue(fields[0], seconds: seconds, minimum: minimum, fixedMinute: fixed,
                       speaker: fields.count > 1 ? fields[1] : "", direction: fields.count > 2 ? fields[2] : "")
    }
}
