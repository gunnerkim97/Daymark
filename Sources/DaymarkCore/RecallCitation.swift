import CryptoKit
import Foundation

/// Locations use Cocoa's UTF-16 representation, as do Research highlights.
/// The end is exclusive. All ranges returned to callers are grapheme-aligned.
public struct RecallRange: Codable, Equatable, Sendable {
    public let location: Int
    public let length: Int
    public var nsRange: NSRange { NSRange(location: location, length: length) }
    init(_ range: NSRange) { location = range.location; length = range.length }
}

/// A citation locates a verbatim passage in a specific saved version of one note.
/// It is deliberately independent of the search that surfaced it.
public struct RecallCitation: Codable, Equatable, Sendable, Identifiable {
    public enum Field: String, Codable, Sendable { case title, body }

    public let noteID: UUID
    public let field: Field
    public let range: RecallRange
    public let line: Int?
    public let page: Int?
    public let title: String
    public let origin: String
    public let sourceURL: String?
    public let updatedAt: Date
    public let noteLink: String
    public let quote: String
    public let anchor: String
    public var id: String { anchor }
    public var position: String {
        if let page { return "Page \(page)" }
        if let line { return "Line \(line)" }
        return "Title"
    }

    public var citedText: String {
        var lines = [quote, "— \(title)"]
        if let page { lines.append("Page \(page)") }
        if let line { lines.append("Line \(line)") }
        if let sourceURL { lines.append(sourceURL) }
        lines.append(noteLink)
        return lines.joined(separator: "\n")
    }

    static let maximumLength = 440
    private static let lineBreaks = try! NSRegularExpression(pattern: #"\r\n|[\r\n\u0085\u2028\u2029]"#)

    /// Bind the exact bytes, version and coordinates. This is a consistency
    /// check for local work, not proof of the material's authorship.
    static func version(_ note: Note) throws -> String {
        let hash = SHA256.hash(data: try Database.encoder().encode(note))
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    init(_ note: Note, version: String, field: Field, range: NSRange) throws {
        let text = field == .title ? note.title : note.body
        guard range.location >= 0, (1...Self.maximumLength).contains(range.length),
              range.location <= text.utf16.count - range.length, let selection = Range(range, in: text)
        else { throw DaymarkError("The passage location is invalid. Search again.") }
        let selected = String(text[selection])
        guard !selected.isEmpty, selected.rangeOfCharacter(from: .newlines) == nil else {
            throw DaymarkError("Choose a passage on a single source line.")
        }
        self.noteID = note.id
        self.field = field
        self.range = RecallRange(range)
        self.quote = selected
        self.title = String(note.title.prefix(200))
        self.origin = String(note.origin.prefix(80))
        self.sourceURL = note.sourceURL.flatMap {
            $0.utf8.count <= 2048 ? LibraryDocuments.website($0)?.absoluteString : nil
        }
        self.updatedAt = note.updatedAt
        self.noteLink = DaymarkLink.record(.note, note.id).address
        self.line = field == .body ? Self.lineBreaks.numberOfMatches(in: text, range: NSRange(location: 0, length: range.location)) + 1 : nil
        if field == .body, note.origin == ResearchSources.pdfOrigin,
           let marker = text[..<selection.lowerBound].range(of: "— Page ", options: .backwards),
           let page = Int(text[marker.upperBound...].prefix(while: \.isNumber)), page > 0 {
            self.page = page
        } else { self.page = nil }
        let target = "r1.\(note.id.uuidString.lowercased()).\(field.rawValue).\(range.location).\(range.length)"
        let digest = SHA256.hash(data: Data((target + "." + version).utf8))
        self.anchor = target + "." + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func parse(_ token: String) throws -> (UUID, Field, NSRange) {
        let problem = DaymarkError("Use a complete passage anchor from Recall.")
        guard token.utf8.count <= 160 else { throw problem }
        let fields = token.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 6, fields[0] == "r1", let id = UUID(uuidString: String(fields[1])),
              let field = Field(rawValue: String(fields[2])),
              let start = Int(fields[3]), start >= 0, start <= Int.max - Self.maximumLength,
              let length = Int(fields[4]), (1...Self.maximumLength).contains(length),
              fields[5].count == 64, fields[5].allSatisfy(\.isHexDigit) else { throw problem }
        return (id, field, NSRange(location: start, length: length))
    }
}

/// Nearby text is only revealed on explicit inspection. It is never folded
/// into the citation or an agent draft.
public struct RecallInspection: Codable, Equatable, Sendable {
    public let citation: RecallCitation
    public let before: String
    public let after: String
    public let clippedBefore: Bool
    public let clippedAfter: Bool

    public init(anchor: String, source: Note, context: Int = 340) throws {
        let (id, field, range) = try RecallCitation.parse(anchor)
        guard (0...800).contains(context) else { throw DaymarkError("Choose up to 800 characters on either side.") }
        guard source.id == id else { throw DaymarkError("This anchor belongs to another note.") }
        let changed = DaymarkError("The note or anchor changed. Search again to check the passage.")
        guard let candidate = try? RecallCitation(source, version: RecallCitation.version(source), field: field, range: range),
              candidate.anchor == anchor else { throw changed }
        citation = candidate
        let text = field == .title ? source.title : source.body
        guard let match = Range(range, in: text) else { throw changed }
        let start = text.index(match.lowerBound, offsetBy: -context, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(match.upperBound, offsetBy: context, limitedBy: text.endIndex) ?? text.endIndex
        before = String(text[start..<match.lowerBound])
        after = String(text[match.upperBound..<end])
        clippedBefore = start != text.startIndex
        clippedAfter = end != text.endIndex
    }

    public init(anchor: String, in database: Database, context: Int = 340) throws {
        let (id, _, _) = try RecallCitation.parse(anchor)
        guard let note = try database.get(Note.self, id: id) else { throw DaymarkError("The source note is no longer available.") }
        try self.init(anchor: anchor, source: note, context: context)
    }
}
