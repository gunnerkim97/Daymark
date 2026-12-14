import Foundation

/// The renderer receives plain characters and a small set of whitelisted styles.
/// In particular, it never receives image, HTML, or executable link attributes.
public struct ReadingSpan: Sendable, Equatable {
    public enum Destination: Equatable, Sendable {
        case website(URL)
        case note(String)
    }
    public let text: String
    public var intent: InlinePresentationIntent = []
    public var highlighted = false
    public var destination: Destination?

    // A code span, image description, or explicit Markdown link is opaque to
    // our local [[reference]] and ==highlight== extensions.
    private static let special = try! NSRegularExpression(
        pattern: #"\[\[([^\[\]\r\n]{1,512})\]\]|==([^=\r\n]{1,1024})=="#
    )

    static func website(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4096, !raw.contains("\\"), let url = LibraryDocuments.website(raw),
              url.absoluteString.utf8.count <= 4096 else { return nil }
        return url
    }

    public static func parse(_ input: String) -> [ReadingSpan] {
        parse(input, written: { _, _ in })
    }

    static func parse(_ input: String, written: (String, NSRange) -> Void) -> [ReadingSpan] {
        let literal = [ReadingSpan(text: input)]
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              appliesSourcePositionAttributes: input.contains("[["))
        guard input.utf8.count < 16_384,
              input.utf8.lazy.filter({ [42, 58, 60, 61, 91, 95, 96, 126].contains($0) }).prefix(257).count <= 256,
              let parsed = try? AttributedString(markdown: input, options: options)
        else { return literal }

        var spans = [ReadingSpan]()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            let intent = (run.inlinePresentationIntent ?? []).intersection(
                [.stronglyEmphasized, .emphasized, .strikethrough, .code]
            )
            if run.imageURL != nil {
                spans.append(ReadingSpan(text: text.isEmpty ? "Image" : text, intent: .emphasized))
            } else if let link = run.link {
                let destination = website(link.absoluteString).map(Destination.website)
                spans.append(ReadingSpan(text: text, intent: intent, destination: destination))
            } else if intent.contains(.code) || (!text.contains("[[") && !text.contains("==")) {
                spans.append(ReadingSpan(text: text, intent: intent))
            } else {
                let source = run.markdownSourcePosition.flatMap { Range($0, in: input) }
                let positions = WrittenLink.positions(in: input, source: source, rendered: text)
                var last = text.startIndex
                for match in special.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let range = Range(match.range, in: text), range.lowerBound >= last else { continue }
                    if range.lowerBound > last {
                        spans.append(ReadingSpan(text: String(text[last..<range.lowerBound]), intent: intent))
                    }
                    if let name = Range(match.range(at: 1), in: text), let position = positions[match.range] {
                        let title = String(text[name])
                        written(title, position)
                        spans.append(ReadingSpan(text: String(text[range]), intent: intent, destination: .note(title)))
                    } else if let highlight = Range(match.range(at: 2), in: text) {
                        spans.append(ReadingSpan(text: String(text[highlight]), intent: intent, highlighted: true))
                    } else {
                        spans.append(ReadingSpan(text: String(text[range]), intent: intent))
                    }
                    last = range.upperBound
                }
                if last < text.endIndex { spans.append(ReadingSpan(text: String(text[last...]), intent: intent)) }
            }
        }
        return spans.isEmpty ? literal : spans
    }
}

extension ReadingDocument.Block {
    var fragments: [String] {
        switch self {
        case .paragraph(let text), .heading(_, let text), .item(_, let text, _), .quote(let text), .citation(_, let text, _):
            return [text]
        case .table(let header, let rows): return header + rows.flatMap { $0 }
        case .divider, .code: return []
        }
    }
}
