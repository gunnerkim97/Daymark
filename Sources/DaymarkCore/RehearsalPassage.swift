import Foundation

/// Like Recall, pin the passage to an exact saved revision, field and range.
/// A Research selection can span multiple lines or exceed Recall's search window.
public struct RehearsalPassage: Codable, Equatable, Sendable {
    public let noteID: UUID
    public let title: String
    public let field: RecallCitation.Field
    public let range: RecallRange
    public let version: String
    public let quote: String
    public let page: Int?
    public let line: Int?

    public var position: String {
        if let page { return "Page \(page)" }
        if let line { return "Line \(line)" }
        return "Title"
    }

    public init(_ note: Note, field: RecallCitation.Field = .body, range: NSRange) throws {
        try self.init(note, version: RecallCitation.version(note), field: field, range: range)
    }

    public init(_ citation: RecallCitation, in note: Note) throws {
        let current = try RecallInspection(anchor: citation.anchor, source: note, context: 0)
        guard current.citation == citation else { throw DaymarkError("This citation changed. Select the passage again.") }
        try self.init(note, field: citation.field, range: citation.range.nsRange)
    }

    /// Research trims the quote but stores the original, untrimmed start.
    /// Never silently jump to a different occurrence of the same text.
    public init(_ highlight: ResearchHighlight, in note: Note) throws {
        let text = note.body
        let problem = DaymarkError("This highlight changed. Select a fresh passage in the source.")
        guard note.id == highlight.sourceID, highlight.sourceTitle == note.title,
              highlight.sourceURL == LibraryDocuments.website(note.sourceURL)?.absoluteString,
              (0..<text.utf16.count).contains(highlight.location),
              let start = Range(NSRange(location: highlight.location, length: 0), in: text)?.lowerBound else {
            throw problem
        }
        let leading = text[start...].prefix(while: \.isWhitespace).utf16.count
        let span = NSRange(location: highlight.location + leading, length: highlight.quote.utf16.count)
        try self.init(note, range: span)
        guard quote.utf8.elementsEqual(highlight.quote.utf8) else { throw problem }
    }

    private init(_ note: Note, version: String, field: RecallCitation.Field, range: NSRange) throws {
        let text = field == .title ? note.title : note.body
        guard let selection = Self.selection(range, in: text) else {
            throw DaymarkError("Select a passage of up to 1,200 characters, including whole letters and emoji.")
        }
        self.noteID = note.id
        self.title = String(note.title.prefix(200))
        self.field = field
        self.range = RecallRange(range)
        self.version = version
        self.quote = String(text[selection])
        if field == .body {
            let prefix = text[..<selection.lowerBound]
            line = 1 + prefix.reduce(0) { $0 + ($1.isNewline ? 1 : 0) }
            if note.origin == ResearchSources.pdfOrigin,
               let marker = prefix.range(of: "— Page ", options: .backwards),
               let number = Int(prefix[marker.upperBound...].prefix(while: \.isNumber)), number > 0 {
                page = number
            } else { page = nil }
        } else {
            line = nil
            page = nil
        }
        try validate()
    }

    /// Range(_:in:) checks Swift Character boundaries, including grapheme
    /// clusters. Bound arithmetic before creating any native selection.
    static func selection(_ range: NSRange, in text: String) -> Range<String.Index>? {
        guard range.location >= 0, (1...4800).contains(range.length),
              range.location <= text.utf16.count - range.length,
              let bounds = Range(range, in: text),
              bounds.lowerBound.samePosition(in: text) != nil,
              bounds.upperBound.samePosition(in: text) != nil else { return nil }
        return bounds
    }

    func validate() throws {
        guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              quote.count <= 1200, (1...4800).contains(range.length),
              range.length == quote.utf16.count, range.location >= 0, range.location <= Int.max - range.length,
              version.count == 64, version.allSatisfy(\.isHexDigit), title.count <= 200, title.utf8.count <= 4096,
              (field == .body ? (line ?? 0) > 0 : line == nil && page == nil),
              page.map({ $0 > 0 }) ?? true else {
            throw DaymarkError("Choose a complete passage of 1 to 1,200 characters.")
        }
    }

    public func matches(_ note: Note) -> Bool {
        guard let fingerprint = try? RecallCitation.version(note) else { return false }
        return matches(note, version: fingerprint)
    }

    func matches(_ note: Note, version: String) -> Bool {
        guard noteID == note.id, self.version == version,
              let candidate = try? Self(note, version: version, field: field, range: range.nsRange) else { return false }
        return candidate == self && quote.utf8.elementsEqual(candidate.quote.utf8)
    }

    /// Only suggest an automatic repair when the exact text is unambiguous.
    /// The caller still needs to inspect and save the replacement.
    public func relocated(in note: Note) -> Self? {
        guard note.id == noteID, !quote.isEmpty else { return nil }
        let text = field == .title ? note.title : note.body
        guard let first = text.range(of: quote, options: .literal),
              let last = text.range(of: quote, options: [.literal, .backwards]), first == last else { return nil }
        return try? Self(note, field: field, range: NSRange(first, in: text))
    }
}

public struct RehearsalPrompt: Codable, Equatable, Sendable {
    public let deck: String
    public let front: String
    public let answer: String
    public let passage: RehearsalPassage?
    /// Relative to the exact passage, in UTF-16 units. Never an offset in
    /// rendered Markdown or an inferred location in the latest source.
    public let blank: RecallRange?

    public init(deck: String, question: String, answer: String, passage: RehearsalPassage? = nil) throws {
        self.deck = deck.trimmingCharacters(in: .whitespacesAndNewlines)
        self.front = question.trimmingCharacters(in: .whitespacesAndNewlines)
        self.answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.passage = passage
        self.blank = nil
        try validate()
    }

    public init(deck: String, passage: RehearsalPassage, blank: NSRange) throws {
        self.deck = deck.trimmingCharacters(in: .whitespacesAndNewlines)
        self.passage = passage
        self.blank = RecallRange(blank)
        (front, answer) = try Self.fill(passage.quote, blank)
        try validate()
    }

    private static func fill(_ text: String, _ range: NSRange) throws -> (String, String) {
        guard let selected = RehearsalPassage.selection(range, in: text) else {
            throw DaymarkError("Select whole characters to hide a phrase.")
        }
        let answer = String(text[selected])
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = text.replacingCharacters(in: selected, with: "")
        guard !trimmed.isEmpty, !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DaymarkError("Select just the answer. Leave enough of the passage to ask the question.")
        }
        let question = text.replacingCharacters(in: selected, with: "_____")
        guard question.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) == nil else {
            throw DaymarkError("The answer also appears in the question. Choose a longer phrase or write a question.")
        }
        return (question, answer)
    }

    var supportsProposal: Bool {
        guard let passage else { return false }
        return blank != nil || answer.utf8.elementsEqual(passage.quote.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
    }

    func validate() throws {
        func meaningful(_ value: String) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !value.contains("\0")
        }
        guard meaningful(deck), deck.count <= 64, deck.utf8.count <= 512,
              deck.rangeOfCharacter(from: .newlines) == nil else { throw DaymarkError("Name your deck in 1 to 64 characters.") }
        guard meaningful(front), front.count <= 1210, front.utf16.count <= 4810 else {
            throw DaymarkError("Write a question of up to 1,200 characters.")
        }
        guard meaningful(answer), answer.count <= 2_000, answer.utf16.count <= 8000 else {
            throw DaymarkError("Write an answer of up to 2,000 characters.")
        }
        try passage?.validate()
        if let blank {
            guard let passage else { throw DaymarkError("A blank needs a source passage.") }
            let (question, response) = try Self.fill(passage.quote, blank.nsRange)
            guard front.utf8.elementsEqual(question.utf8), answer.utf8.elementsEqual(response.utf8) else {
                throw DaymarkError("The blank no longer matches its passage.")
            }
        }
    }
}
