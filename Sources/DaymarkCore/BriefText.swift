import CryptoKit
import Foundation

enum BriefText {
    static let passageLimit = 4_800
    static let prefix = try! NSRegularExpression(pattern: #"^(?:[-*•]\s+(?:\[[ xX]\]\s+)?|(?:\d{1,4}[.)]|\[[ xX]\])\s+)"#)

    static func second(_ date: Date) -> Date { Date(timeIntervalSince1970: floor(date.timeIntervalSince1970)) }

    static func line(_ value: String, max: Int, label: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.utf8.count <= max * 12, value.count <= max,
              value.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil else {
            throw DaymarkError("Use a single line of 1 to \(max) characters for each \(label).")
        }
    }

    static func body(_ text: String) throws {
        guard !text.utf8.contains(0), text.utf16.count <= ManuscriptDraft.sectionLimit else {
            throw DaymarkError("Keep the draft within 120,000 UTF-16 units and remove null characters.")
        }
    }

    static func question(_ text: String) throws {
        guard text.utf8.count <= 8_000, text.count <= 1_200, !text.utf8.contains(0) else {
            throw DaymarkError("Keep the note within 1,200 characters and remove null characters.")
        }
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).backupHex
    }

    /// Used to identify repeated wording, never to relocate selected text.
    static func fold(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func plain(_ text: String) -> String {
        fold(text).filter { !$0.isPunctuation && !$0.isWhitespace }
    }

    static func mirrors(_ text: String, requirement: String) -> Bool {
        let wording = plain(requirement)
        return !wording.isEmpty && plain(text) == wording
    }

    static func bounds(_ range: NSRange, length: Int) -> Bool {
        range.location >= 0 && range.length > 0 && range.location < length && range.length <= length - range.location
    }

    static func quote(_ range: NSRange, in text: String) -> String? {
        guard bounds(range, length: text.utf16.count), range.length <= passageLimit,
              let indices = Range(range, in: text),
              indices.lowerBound.samePosition(in: text) != nil, indices.upperBound.samePosition(in: text) != nil else { return nil }
        let value = String(text[indices])
        return value.allSatisfy(\.isWhitespace) ? nil : value
    }
}

/// Offsets come directly from NSTextView. CRLF is one break. A link may
/// span paragraphs, composed accents, Hangul jamo and emoji sequences.
struct BriefIndex {
    let body: String
    let raw: NSString
    private let bytes: Data
    private let starts: [Int]

    init(_ text: String) {
        body = text
        bytes = Data(text.utf8)
        raw = NSString(characters: Array(text.utf16), length: text.utf16.count)
        var lines = [0]
        var offset = 0
        while offset < raw.length {
            let next = NSMaxRange(raw.lineRange(for: NSRange(location: offset, length: 0)))
            guard next > offset else { break }
            if next < raw.length { lines.append(next) }
            offset = next
        }
        starts = lines
    }

    func line(at offset: Int) -> Int {
        var lo = 0, hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] <= offset { lo = mid + 1 }
            else { hi = mid }
        }
        return lo
    }

    /// A duplicate includes overlapping matches. Searching after the end of
    /// the first match would miss the second "aba" in "ababa".
    func match(_ quote: String) -> (first: NSRange, repeated: Bool)? {
        // A literal byte match avoids repeatedly scanning a bridged NSString.
        // Convert the exact result back to the UTF-16 offsets AppKit uses.
        let needle = Data(quote.utf8)
        guard !needle.isEmpty, let match = bytes.range(of: needle) else { return nil }
        let utf8 = body.utf8
        let start = utf8.index(utf8.startIndex, offsetBy: match.lowerBound)
        let end = utf8.index(start, offsetBy: match.count)
        let repeated = bytes.range(of: needle, in: (match.lowerBound + 1)..<bytes.endIndex) != nil
        return (NSRange(start..<end, in: body), repeated)
    }

    func passage(_ range: NSRange, item: BriefRequirement, draft: UUID) throws -> BriefPassage {
        guard let quote = BriefText.quote(range, in: body), let found = match(quote) else {
            throw DaymarkError("Select complete characters in this draft, up to 4,800 UTF-16 units.")
        }
        let repeated = found.first != range || found.repeated
        return BriefPassage(id: UUID(), requirementRevision: item.revision, draftRevision: draft,
                            range: range, digest: BriefText.digest(quote), line: line(at: range.location),
                            lastLine: line(at: NSMaxRange(range) - 1), repeated: repeated,
                            copied: BriefText.mirrors(quote, requirement: item.text))
    }

    /// Never search for the nearest occurrence in a revised draft. Both
    /// revisions must have exactly one literal match and identical lines
    /// around that occurrence. Checks always reopen even for a safe move.
    func preserving(_ old: BriefPassage, previous: BriefIndex, item: BriefRequirement, draft: UUID) -> BriefPassage? {
        guard !old.repeated, let quote = BriefText.quote(old.range, in: previous.body),
              BriefText.digest(quote) == old.digest, let found = match(quote), !found.repeated,
              let passage = try? self.passage(found.first, item: item, draft: draft) else { return nil }
        func context(_ text: NSString, _ range: NSRange) -> String {
            var start = 0, end = 0
            text.getLineStart(&start, end: nil, contentsEnd: &end, for: range)
            return text.substring(with: NSRange(location: start, length: end - start))
        }
        guard context(previous.raw, old.range).utf8.elementsEqual(context(raw, found.first).utf8) else { return nil }
        return passage
    }
}
