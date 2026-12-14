import Foundation

/// A view of an answer. Source material is never edited, fetched, or evaluated.
/// A document over the layout limits goes straight to the paged source reader.
public struct ReadingDocument: Sendable {
    public enum Marker: Equatable, Sendable {
        case list, number(String), check(Bool), reference(String)
    }
    public enum Block: Equatable, Sendable {
        case paragraph(String)
        case heading(level: Int, text: String)
        case item(Marker, text: String, depth: Int)
        case quote(String)
        case citation(number: String, title: String, website: URL)
        case code(language: String?, body: String)
        case table(header: [String], rows: [[String]])
        case divider
    }
    public let blocks: [Block]
    public let requiresSource: Bool
    private let fragments: [String: [ReadingSpan]]

    public func spans(for text: String) -> [ReadingSpan] {
        fragments[text] ?? [ReadingSpan(text: text)]
    }

    public init(text: String) {
        var markup = [String: [ReadingSpan]]()
        if text.utf8.count <= 131_072, let parsed = Scanner(text).parse() {
            for text in parsed.flatMap(\.fragments) where markup[text] == nil {
                if Task.isCancelled { break }
                markup[text] = ReadingSpan.parse(text)
            }
            blocks = parsed
            requiresSource = false
        } else {
            blocks = []
            requiresSource = true
        }
        fragments = markup
    }

    /// Move through a large literal source by whole graphemes. A single very
    /// large grapheme is still one page. Prefer breaking at a recent newline.
    public static func sourcePage(_ source: Substring) -> Substring {
        guard !source.isEmpty else { return source }
        var bytes = 0, lines = 0
        var boundary: String.Index?
        for index in source.indices {
            if bytes >= 16_384 || lines >= 320 { return source[..<(boundary ?? index)] }
            let char = source[index]
            bytes += char.utf8.count
            if char.isNewline {
                lines += 1
                if bytes >= 13_000 || lines >= 300 { boundary = source.index(after: index) }
            }
        }
        return source
    }
}

private struct Scanner {
    typealias Block = ReadingDocument.Block
    typealias Marker = ReadingDocument.Marker
    let lines: [Substring]

    init(_ text: String) {
        // Retain each line terminator to copy indented code, CRLFs and tabs
        // exactly. Character.isNewline treats a CRLF pair as a single break.
        var result = [Substring]()
        var start = text.startIndex
        for index in text.indices where text[index].isNewline {
            let end = text.index(after: index)
            result.append(text[start..<end])
            start = end
            if result.count > 4096 { break }
        }
        if start < text.endIndex { result.append(text[start...]) }
        lines = result
    }

    private func line(_ i: Int) -> String {
        lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func parse() -> [Block]? {
        guard lines.count <= 4096 else { return nil }
        var result = [Block]()
        var index = 0, cells = 0
        var paragraph = [String]()
        func finishParagraph() {
            guard !paragraph.isEmpty else { return }
            result.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph.removeAll(keepingCapacity: true)
        }
        while index < lines.count {
            guard result.count <= 240, !Task.isCancelled else { return nil }
            let entry = line(index)
            if entry.isEmpty {
                finishParagraph()
            } else if let fence = fence(entry) {
                finishParagraph()
                let first = index + 1
                index = first
                while index < lines.count {
                    let end = line(index)
                    if end.hasPrefix(fence.marker) && end.allSatisfy({ $0 == fence.marker.first }) { break }
                    index += 1
                }
                result.append(.code(language: fence.language, body: lines[first..<index].joined()))
            } else if entry.hasPrefix(">") {
                finishParagraph()
                var quote = [String]()
                repeat {
                    let value = line(index).dropFirst()
                    quote.append(String(value.first == " " ? value.dropFirst() : value))
                    index += 1
                } while index < lines.count && line(index).hasPrefix(">")
                result.append(.quote(quote.joined(separator: "\n")))
                continue
            } else if let title = heading(entry) {
                finishParagraph()
                result.append(title)
            } else if isRule(entry) {
                finishParagraph()
                result.append(.divider)
            } else if let item = item(index, entry) {
                finishParagraph()
                // Saved research answers keep the full URL on its own line.
                // Treat only this exact pair as a single bibliography entry.
                if case .item(.reference(let number), let title, 0) = item,
                   index + 1 < lines.count, let url = ReadingSpan.website(line(index + 1)) {
                    result.append(.citation(number: number, title: title, website: url))
                    index += 1
                } else {
                    result.append(item)
                }
            } else if entry.contains("|"), index + 1 < lines.count,
                      let header = columns(entry), let widths = columns(line(index + 1)),
                      header.count == widths.count, widths.allSatisfy(isTableDivider) {
                finishParagraph()
                var rows = [[String]]()
                index += 2
                cells += header.count
                while index < lines.count, let row = columns(line(index)), row.count == header.count {
                    cells += row.count
                    guard cells <= 384 else { return nil }
                    rows.append(row)
                    index += 1
                }
                result.append(.table(header: header, rows: rows))
                continue
            } else {
                // Preserve internal line breaks and indentation in prose.
                let original = lines[index]
                paragraph.append(String(original.last?.isNewline == true ? original.dropLast() : original))
            }
            index += 1
        }
        finishParagraph()
        guard result.count <= 240, cells <= 384 else { return nil }
        return result
    }

    private func heading(_ line: String) -> Block? {
        let marks = line.prefix { $0 == "#" }
        guard (1...6).contains(marks.count) else { return nil }
        let rest = line.dropFirst(marks.count)
        guard rest.first?.isWhitespace == true else { return nil }
        return .heading(level: marks.count, text: rest.trimmingCharacters(in: .whitespaces))
    }

    private func isRule(_ line: String) -> Bool {
        guard let char = line.first, ["-", "_", "*"].contains(char), line.count >= 3 else { return false }
        return line.allSatisfy { $0 == char }
    }

    private func item(_ index: Int, _ line: String) -> Block? {
        guard let space = line.firstIndex(where: \.isWhitespace) else { return nil }
        let token = line[..<space]
        var text = line[space...].drop(while: \.isWhitespace)
        guard !text.isEmpty else { return nil }
        let indent = lines[index].prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let depth = min(3, indent / 2)
        func number(_ value: Substring) -> Bool {
            (1...6).contains(value.count) && value.allSatisfy { $0.isASCII && $0.isNumber }
        }
        let marker: Marker
        if ["-", "+", "*", "•"].contains(token) {
            marker = .list
        } else if token.first == "[", token.last == "]", number(token.dropFirst().dropLast()) {
            return .item(.reference(String(token)), text: String(text), depth: depth)
        } else if token.last == ")" || token.last == ".", number(token.dropLast()) {
            marker = .number(String(token.dropLast()))
        } else { return nil }
        if ["[ ]", "[X]", "[x]"].contains(text.prefix(3)), text.dropFirst(3).first?.isWhitespace == true {
            let done = !text.hasPrefix("[ ]")
            text = text.dropFirst(3).drop(while: \.isWhitespace)
            return .item(.check(done), text: String(text), depth: depth)
        }
        return .item(marker, text: String(text), depth: depth)
    }

    private func fence(_ line: String) -> (marker: Substring, language: String?)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let marker = line.prefix { $0 == first }
        guard marker.count >= 3 else { return nil }
        let suffix = line.dropFirst(marker.count)
        if first == "`" && suffix.contains(first) { return nil }
        let language = suffix.split(whereSeparator: \.isWhitespace).first.map(String.init)
        return (marker, language.flatMap { $0.count <= 40 ? $0 : nil })
    }

    private func columns(_ entry: String) -> [String]? {
        guard entry.contains("|") else { return nil }
        var row = [String]()
        var value = ""
        var escaped = false, inCode = false
        for char in entry {
            if escaped {
                if char != "|" { value.append("\\") }
                value.append(char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == "|" && !inCode {
                row.append(value.trimmingCharacters(in: .whitespaces))
                if row.count > 13 { return nil }
                value = ""
            } else {
                if char == "`" { inCode.toggle() }
                value.append(char)
            }
        }
        if escaped { value.append("\\") }
        if entry.first == "|", row.first == "" { row.removeFirst() }
        if !value.isEmpty { row.append(value.trimmingCharacters(in: .whitespaces)) }
        return (2...12).contains(row.count) ? row : nil
    }

    private func isTableDivider(_ token: String) -> Bool {
        var line = token[...]
        if line.first == ":" { line = line.dropFirst() }
        if line.last == ":" { line = line.dropLast() }
        return line.count >= 3 && line.allSatisfy { $0 == "-" }
    }
}
