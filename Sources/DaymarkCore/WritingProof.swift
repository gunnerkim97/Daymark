import Foundation

public struct WritingMarker: Equatable, Sendable {
    static let pattern = try! NSRegularExpression(pattern: "⟦[CQ]:[0-9A-F]{8}⟧")
    public let key: String
    public let quotes: Bool
    public let range: NSRange

    public static func scan(_ text: String) -> [Self] {
        let ns = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            let marker = ns.substring(with: match.range)
            return Self(key: String(marker.dropFirst(3).prefix(8)), quotes: marker.hasPrefix("⟦Q"), range: match.range)
        }
    }

    static func brokenRange(_ text: String, excluding markers: [Self]) -> NSRange? {
        let ns = text as NSString
        let delimiters = CharacterSet(charactersIn: "⟦⟧")
        var start = 0
        for marker in markers {
            let gap = NSRange(location: start, length: marker.range.location - start)
            let result = ns.rangeOfCharacter(from: delimiters, options: [], range: gap)
            if result.location != NSNotFound { return result }
            start = NSMaxRange(marker.range)
        }
        let result = ns.rangeOfCharacter(from: delimiters, options: [],
                                         range: NSRange(location: start, length: ns.length - start))
        return result.location == NSNotFound ? nil : result
    }
}

/// A proof is an exact, immutable projection. Adding a source to the shelf
/// alone never puts its title, quotation, URL or Library ID in the file.
public struct WritingProof: Sendable {
    public enum State: String, Sendable {
        case verified = "Verified"
        case changed = "Source changed"
        case missing = "Missing note"
        case unavailable = "Library off"
    }

    public struct Issue: Identifiable, Sendable {
        public let id = UUID()
        public let message: String
        public let sectionID: UUID
        public let sourceID: UUID?
        public let range: NSRange?
    }

    public struct Reference: Identifiable, Sendable {
        public var id: UUID { source.id }
        public let number: Int
        public let source: ManuscriptSource
        public let url: String?
        public var uses = 0
        public var quotations = 0
    }

    public let manuscript: Manuscript
    public let includeURLs: Bool
    public let states: [UUID: State]
    public let firstUse: [UUID: UUID]
    public let references: [Reference]
    public let issues: [Issue]
    public let markdown: String?
    public let readingText: [UUID: String]

    /// An outline edit does not require recompiling the book or hashing
    /// its sources again. Cache these checks by pins and Library snapshot.
    public static func inspect(_ sources: [ManuscriptSource], notes: [Note]?) -> [UUID: State] {
        let index = Dictionary((notes ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return inspect(sources, library: index, enabled: notes != nil)
    }

    private static func inspect(_ sources: [ManuscriptSource], library index: [UUID: Note], enabled: Bool) -> [UUID: State] {
        var status: [UUID: State] = [:]
        var fingerprints: [UUID: String] = [:]
        for source in sources {
            let passage = source.passage
            guard let note = index[passage.noteID] else {
                status[source.id] = enabled ? .missing : .unavailable
                continue
            }
            let fingerprint = fingerprints[note.id] ?? (try? RecallCitation.version(note)) ?? ""
            fingerprints[note.id] = fingerprint
            status[source.id] = passage.matches(note, version: fingerprint) ? .verified : .changed
        }
        return status
    }

    public init(_ manuscript: Manuscript, notes: [Note]?, includeURLs: Bool = false) {
        self.manuscript = manuscript
        self.includeURLs = includeURLs
        let draft = manuscript.draft
        let sources = Dictionary(draft.sources.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let index = Dictionary((notes ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let status = Self.inspect(draft.sources, library: index, enabled: notes != nil)
        states = status

        var firstUse = [UUID: UUID]()
        var issues = [Issue]()
        var numbering = [UUID: Int]()
        var references = [Reference]()
        var prose = [UUID: String]()
        var output = "# \(Self.heading(draft.title))\n"
        var total = 0
        for section in draft.sections {
            func problem(_ message: String, _ range: NSRange?, source: UUID? = nil) {
                issues.append(Issue(message: message, sectionID: section.id, sourceID: source, range: range))
            }
            let text = section.body as NSString
            let markers = WritingMarker.scan(section.body)
            if let broken = WritingMarker.brokenRange(section.body, excluding: markers) {
                problem("Incomplete marker. Remove it and insert a new citation.", broken)
            }
            total += markers.count
            guard total <= 1200 else {
                problem("Compile up to 1,200 citations at a time. Divide a longer work into volumes.", nil)
                break
            }
            output += "\n## \(Self.heading(section.title))\n\n"
            var offset = 0
            var plain = ""
            for marker in markers {
                let gap = NSRange(location: offset, length: marker.range.location - offset)
                plain += text.substring(with: gap)
                output += Self.escape(text.substring(with: gap))
                offset = NSMaxRange(marker.range)
                guard let source = sources[marker.key], let state = status[source.id] else {
                    plain += text.substring(with: marker.range)
                    problem("Unknown citation \(marker.key). Replace it from the shelf.", marker.range)
                    continue
                }
                if numbering[source.id] == nil {
                    firstUse[source.id] = section.id
                    numbering[source.id] = references.count
                    let url = includeURLs ? LibraryDocuments.website(index[source.passage.noteID]?.sourceURL)?.absoluteString : nil
                    references.append(Reference(number: references.count + 1, source: source, url: url))
                    if state != .verified {
                        problem(state.rawValue, marker.range, source: source.id)
                    }
                }
                guard let index = numbering[source.id] else { continue }
                references[index].uses += 1
                guard state == .verified else {
                    plain += text.substring(with: marker.range)
                    continue
                }
                if marker.quotes {
                    references[index].quotations += 1
                    plain += "“\(source.passage.quote)” "
                    output += "“\(Self.escape(source.passage.quote))” "
                }
                plain += "[\(index + 1)]"
                output += "[\(index + 1)]"
            }
            prose[section.id] = plain + text.substring(from: offset)
            output += Self.escape(text.substring(from: offset)) + "\n"
        }
        if !references.isEmpty {
            output += "\n## Bibliography\n\n"
            for ref in references {
                output += "\(ref.number). \(Self.heading(ref.source.passage.title)) — \(ref.source.passage.position)"
                if let url = ref.url { output += " <\(url)>" }
                output += "\n"
            }
        }
        self.readingText = prose
        self.firstUse = firstUse
        self.references = references
        self.issues = issues
        self.markdown = issues.isEmpty ? output : nil
    }

    private static func heading(_ text: String) -> String {
        escape(text.components(separatedBy: .newlines).joined(separator: " "))
    }

    /// The editor is plain text. Escape Markdown operators, including those
    /// in imported research. Only reviewed bibliography URLs become links.
    private static func escape(_ text: String) -> String {
        var result = ""
        let punctuation = CharacterSet(charactersIn: "\\\u{60}*_{}[]<>#|!~&")
        for scalar in text.unicodeScalars {
            if punctuation.contains(scalar) { result.append("\\") }
            result.unicodeScalars.append(scalar)
        }
        return result
    }
}
