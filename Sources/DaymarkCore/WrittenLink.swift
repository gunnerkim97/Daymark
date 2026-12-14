import Foundation

/// Scan the source text once, retaining original UTF-16 positions and line
/// numbers. A bracket pair inside an example should not create a graph edge.
struct WrittenLink: Sendable {
    let key: String
    let text: String
    let line: Int
    let range: NSRange
    private static let whitespace = CharacterSet.whitespaces as NSCharacterSet
    private static let pair = try! NSRegularExpression(pattern: #"\[\[([^\[\]\r\n]{1,512})\]\]"#)

    static func scan(_ body: String, found: (WrittenLink) -> Void) {
        let buffer = body as NSString
        guard buffer.range(of: "[[", options: .literal).location != NSNotFound else { return }
        var position = 0, number = 0
        var fence: (character: Character, width: Int)?
        while position < buffer.length {
            var end = 0, content = 0
            buffer.getLineStart(nil, end: &end, contentsEnd: &content, for: NSRange(location: position, length: 0))
            let range = NSRange(location: position, length: content - position)
            number += 1
            position = end
            guard range.length > 0 else { continue }
            let first = buffer.character(at: range.location)
            if first == 96 || first == 126 || Self.whitespace.characterIsMember(first) {
                let trimmed = buffer.substring(with: range).trimmingCharacters(in: .whitespaces)
                if let current = fence {
                    if trimmed.count >= current.width && trimmed.allSatisfy({ $0 == current.character }) { fence = nil }
                    continue
                }
                if let lead = trimmed.first, lead == "~" || lead == "\u{60}" {
                    let width = trimmed.prefix { $0 == lead }.count
                    if width >= 3 && (lead == "~" || !trimmed.dropFirst(width).contains(lead)) {
                        fence = (lead, width)
                        continue
                    }
                }
            }
            guard fence == nil, buffer.range(of: "[[", options: .literal, range: range).location != NSNotFound else { continue }
            let line = buffer.substring(with: range)
            func add(_ title: String, _ offset: NSRange) {
                let key = LibraryIndex.key(title)
                guard !key.isEmpty else { return }
                let absolute = NSRange(location: range.location + offset.location, length: offset.length)
                found(WrittenLink(key: key, text: title, line: number, range: absolute))
            }

            // A plain title needs no Markdown parse. For a formatted line use
            // the very same run boundaries and opaque regions as the reader.
            if line.utf8.contains(where: looksLikeMarkdown) {
                _ = ReadingSpan.parse(line, written: add)
            } else {
                for match in pair.matches(in: line, range: NSRange(location: 0, length: range.length)) {
                    guard let title = Range(match.range(at: 1), in: line),
                          Range(match.range, in: line) != nil else { continue }
                    add(String(line[title]), match.range)
                }
            }
        }
    }

    // Ampersand, parentheses, Markdown emphasis, HTML, highlights,
    // escaping and code delimiters can change the visible spelling.
    private static func looksLikeMarkdown(_ byte: UInt8) -> Bool {
        switch byte {
        case 38, 40, 42, 60, 61, 92, 95, 96, 126: true
        default: false
        }
    }

    /// Markdown may remove escapes or decode entities in a run. Require a
    /// literal spelling in the source, matching repeated occurrences by order.
    /// Reject a spelling if extra occurrences were synthesized by the parser.
    static func positions(in input: String, source: Range<String.Index>?, rendered: String) -> [NSRange: NSRange] {
        guard let source, input.contains("[["), rendered.contains("[[") else { return [:] }
        let raw = String(input[source])
        let offset = NSRange(source, in: input).location
        let buffer = raw as NSString
        func groups(_ text: String) -> [String: [NSRange]] {
            var result = [String: [NSRange]]()
            for match in pair.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text) else { continue }
                result[String(text[range]), default: []].append(match.range)
            }
            return result
        }
        let original = groups(raw)
        let visible = raw.utf8.elementsEqual(rendered.utf8) ? original : groups(rendered)
        var result = [NSRange: NSRange]()
        for (spelling, positions) in original {
            guard let spans = visible[spelling], positions.count == spans.count else { continue }
            for (rawRange, shown) in zip(positions, spans) {
                var slashes = 0
                while rawRange.location > slashes && buffer.character(at: rawRange.location - slashes - 1) == 92 {
                    slashes += 1
                }
                if slashes % 2 == 0 {
                    result[shown] = NSRange(location: offset + rawRange.location, length: rawRange.length)
                }
            }
        }
        return result
    }
}

extension Note {
    /// Users may remove a reference while editing a note. Only keep bindings
    /// whose exact normalized title still occurs in the text they save.
    mutating func discardAbsentChoices() {
        guard let choices = referenceChoices else { return }
        var kept: [String: UUID] = [:]
        WrittenLink.scan(body) { item in
            if let id = choices[item.key], id != self.id { kept[item.key] = id }
        }
        referenceChoices = kept.isEmpty ? nil : kept
    }

    var validReferenceChoices: Bool {
        guard let choices = referenceChoices else { return true }
        guard !choices.isEmpty, choices.count <= 5000, !choices.values.contains(id) else { return false }
        var missing = Set(choices.keys)
        WrittenLink.scan(body) { item in missing.remove(item.key) }
        return missing.isEmpty
    }
}
