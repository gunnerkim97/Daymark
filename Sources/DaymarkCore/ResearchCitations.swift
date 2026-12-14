import Foundation
import CryptoKit

/// Source order belongs to the saved answer. The active source list may be
/// edited independently. No source text is duplicated in this index.
public struct ResearchBibliography: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let id: UUID
        public let signature: String?
    }
    public let answer: UUID
    public let sources: [Entry]
    public let responseBytes: Int
    public let bodyHash: String

    public init(answer: Note, response: String, order: [UUID], notes: [UUID: Note]) {
        self.answer = answer.id
        sources = order.map { Entry(id: $0, signature: notes[$0].map(Self.fingerprint)) }
        responseBytes = response.utf8.count
        bodyHash = Self.hash(answer.body)
    }

    func valid(for id: UUID?) -> Bool {
        func digest(_ value: String) -> Bool {
            value.utf8.count == 64 && value.unicodeScalars.allSatisfy { $0.isASCII && $0.properties.isHexDigit }
        }
        return id == answer && sources.count <= ResearchService.sourceLimit &&
            Set(sources.map(\.id)).count == sources.count &&
            (1...ResearchSources.maxTextBytes).contains(responseBytes) && digest(bodyHash) &&
            sources.allSatisfy { $0.id != answer && ($0.signature.map(digest) ?? true) }
    }

    private static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func fingerprint(_ note: Note) -> String {
        let address = note.sourceURL ?? ""
        return hash("\(note.title.utf8.count):\(note.title)\(address.utf8.count):\(address)" + note.body)
    }

    func originalText(in note: Note) -> String? {
        guard valid(for: note.id), Self.hash(note.body) == bodyHash,
              responseBytes <= note.body.utf8.count else { return nil }
        return String(bytes: note.body.utf8.prefix(responseBytes), encoding: .utf8)
    }
}

public struct ResearchCitations: Sendable {
    public struct Mark: Sendable, Equatable, Identifiable {
        public var id: Int { range.location }
        public let range: NSRange
        public let line: Int
        public let number: Int
        public let page: Int?
        public let unresolved: Bool
        public let label: String

        public func reference(_ number: Int, unresolved: Bool = false) -> String {
            "[" + (unresolved ? "?" : "") + String(number) + (page.map { ", p. \($0)" } ?? "") + "]"
        }
    }

    public let text: String
    public let marks: [Mark]
    public let overflow: Bool
    public static let limit = 2_000

    public init(_ text: String) {
        self.text = text
        let found = Self.scan(text)
        overflow = found.count > Self.limit
        marks = Array(found.prefix(Self.limit))
    }

    public func excerpt(_ mark: Mark, radius: Int = 80) -> String {
        let context = surrounding(mark, radius: radius)
        return context.before + mark.label + context.after
    }

    public func surrounding(_ mark: Mark, radius: Int = 76) -> (before: String, after: String) {
        let buffer = text as NSString
        guard mark.range.location >= 0, mark.range.length <= buffer.length - mark.range.location else { return ("", "") }
        let width = min(400, max(0, radius))
        let lower = max(0, mark.range.location - width)
        let upper = min(buffer.length, NSMaxRange(mark.range) + width)
        let range = buffer.rangeOfComposedCharacterSequences(for: NSRange(location: lower, length: upper - lower))
        let left = NSRange(location: range.location, length: mark.range.location - range.location)
        let right = NSRange(location: NSMaxRange(mark.range), length: NSMaxRange(range) - NSMaxRange(mark.range))
        return ((range.location > 0 ? "…" : "") + buffer.substring(with: left),
                buffer.substring(with: right) + (NSMaxRange(range) < buffer.length ? "…" : ""))
    }

    /// Only the displayed occurrence is changed. A replacement for an
    /// unrelated source must not inherit the previous source's page.
    public func replacing(_ mark: Mark, with number: Int?) throws -> String {
        guard marks.contains(mark), number.map({ (1...ResearchService.sourceLimit).contains($0) }) ?? true else {
            throw DaymarkError("Review the current citation and choose a source again.")
        }
        return (text as NSString).replacingCharacters(in: mark.range, with: number.map { "[\($0)]" } ?? "")
    }

    public func resolve(_ mark: Mark, in question: ResearchQuestion) -> UUID? {
        guard !mark.unresolved, mark.number > 0, mark.number <= question.sourceIDs.count else { return nil }
        return question.sourceIDs[mark.number - 1]
    }

    public func replacingAll(_ transform: (Mark) -> String?) -> String {
        let original = text as NSString
        var result = ""
        var position = 0
        for mark in marks {
            guard let replacement = transform(mark) else { continue }
            result += original.substring(with: NSRange(location: position, length: mark.id - position))
            result += replacement
            position = NSMaxRange(mark.range)
        }
        result += original.substring(from: position)
        return result
    }

    // Restrict transformations to Daymark's two citation forms. Consume
    // inline code, escaped characters, explicit links and wiki links first.
    private static let tokens = try! NSRegularExpression(
        pattern: #"\\.|\[\[[^\]\r\n]*\]\]|!?\[[^\[\]\r\n]*\]\([^\r\n)]*\)|\x60+|(?<![!\[])\[(\??)([0-9]{1,6})(?:,\s*p\.\s*([0-9]{1,7}))?\](?![\]\(:])"#
    )

    private static func scan(_ text: String) -> [Mark] {
        guard text.contains("[") else { return [] }
        let buffer = text as NSString
        var found: [Mark] = []
        var cursor = 0, line = 0
        var fence: (unichar, Int)?
        while cursor < buffer.length && found.count <= limit {
            var end = 0, contentEnd = 0
            buffer.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: cursor, length: 0))
            let range = NSRange(location: cursor, length: contentEnd - cursor)
            line += 1
            cursor = end
            var head = range.location
            while head < contentEnd && [32,9].contains(buffer.character(at: head)) { head += 1 }
            if head == contentEnd { continue }
            let lead = buffer.character(at: head)
            if lead == 96 || lead == 126 {
                var index = head
                while index < contentEnd && buffer.character(at: index) == lead { index += 1 }
                if let boundary = fence {
                    if lead == boundary.0, index - head >= boundary.1,
                       buffer.substring(with: NSRange(location: index, length: contentEnd - index))
                        .trimmingCharacters(in: .whitespaces).isEmpty { fence = nil }
                    continue
                }
                if index - head >= 3 { fence = (lead, index - head); continue }
            }
            guard fence == nil, buffer.range(of: "[", options: .literal, range: range).location != NSNotFound else { continue }
            var backticks = 0
            let slice = buffer.substring(with: range)
            let local = slice as NSString
            tokens.enumerateMatches(in: slice, range: NSRange(location: 0, length: local.length)) { match, _, stop in
                guard let match else { return }
                if local.character(at: match.range.location) == 96 {
                    if backticks == 0 { backticks = match.range.length }
                    else if backticks == match.range.length { backticks = 0 }
                    return
                }
                guard backticks == 0, match.range(at: 2).location != NSNotFound,
                      let number = Int(local.substring(with: match.range(at: 2))) else { return }
                let locator = match.range(at: 3)
                let page = locator.location == NSNotFound ? nil : Int(local.substring(with: locator))
                let full = NSRange(location: range.location + match.range.location, length: match.range.length)
                found.append(Mark(range: full, line: line, number: number, page: page,
                                  unresolved: match.range(at: 1).length > 0, label: local.substring(with: match.range)))
                if found.count > limit { stop.pointee = true }
            }
        }
        return found
    }
}

public struct ResearchRevision: Sendable {
    public let text: String
    public let remapped: Int
    public let uncertain: Int
    public let changed: Set<UUID>
    public let recognized: Bool

    public init(answer: Note, question: ResearchQuestion, notes: [UUID: Note]) throws {
        let prior = question.synthesisID == answer.id ? question.bibliography : nil
        let original = prior?.originalText(in: answer)
        let source = original ?? Self.legacyResponse(answer.body)
        try self.init(text: source, order: original == nil ? nil : prior?.sources, question: question, notes: notes)
    }

    public init(text: String, previous: ResearchQuestion, priorNotes: [UUID: Note],
                question: ResearchQuestion, notes: [UUID: Note]) throws {
        let order = previous.sourceIDs.map { id in
            ResearchBibliography.Entry(id: id, signature: priorNotes[id].map(ResearchBibliography.fingerprint))
        }
        try self.init(text: text, order: order, question: question, notes: notes)
    }

    private init(text source: String, order: [ResearchBibliography.Entry]?,
                 question: ResearchQuestion, notes: [UUID: Note]) throws {
        let citations = ResearchCitations(source)
        guard !citations.overflow else { throw DaymarkError("The previous answer contains more than 2,000 citations.") }
        let index = order ?? []
        var remapped = 0, uncertain = 0
        var changed = Set<UUID>()
        var checked = Set<UUID>()
        text = citations.replacingAll { mark in
            if mark.unresolved { uncertain += 1; return nil }
            guard mark.number > 0, mark.number <= index.count,
                  let target = question.sourceIDs.firstIndex(of: index[mark.number - 1].id),
                  let note = notes[question.sourceIDs[target]] else {
                uncertain += 1
                return mark.reference(mark.number, unresolved: true)
            }
            if checked.insert(note.id).inserted, index[mark.number - 1].signature != ResearchBibliography.fingerprint(note) {
                changed.insert(note.id)
            }
            guard target + 1 != mark.number else { return nil }
            remapped += 1
            return mark.reference(target + 1)
        }
        self.recognized = order != nil
        self.remapped = remapped
        self.uncertain = uncertain
        self.changed = changed
    }

    public static func unverified(_ text: String) throws -> String {
        let citations = ResearchCitations(text)
        guard !citations.overflow else { throw DaymarkError("Choose a shorter draft with up to 2,000 citations.") }
        return citations.replacingAll { $0.reference($0.number, unresolved: true) }
    }

    private static func legacyResponse(_ text: String) -> String {
        var result = text
        if let section = result.range(of: "\n\n## Sources\n\n[1] ", options: .backwards) {
            result.removeSubrange(section.lowerBound...)
            if let highlights = result.range(of: "\n\n## Highlights\n\n> ", options: .backwards) {
                result.removeSubrange(highlights.lowerBound...)
            }
        }
        return result
    }
}
