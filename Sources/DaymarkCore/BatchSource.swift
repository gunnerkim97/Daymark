import Foundation

public struct BatchStep: Encodable, Equatable, Sendable {
    public let title: String
    public let isDone: Bool
}

/// Keep original line numbers even for blank lines and indented steps. They
/// serve as stable row IDs for selections, errors and the CLI review digest.
struct BatchSource: Sendable {
    let line: Int
    var title: String
    let checked: Bool
    var steps: [BatchStep] = []
    var shortcuts: Bool
    var projectID: UUID?

    static func read(_ text: String, projectID: UUID?, shortcuts: Bool) throws -> [BatchSource] {
        guard text.utf8.count <= 524_288 else { throw DaymarkError("Paste at most 512 KB at once.") }
        var items: [BatchSource] = []
        var previousIndent: Int?
        var steps = 0
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (offset, raw) in lines.enumerated() {
            let indent = raw.prefix(while: \.isWhitespace)
            let trim = raw.dropFirst(indent.count)
            guard !trim.isEmpty else { continue }
            let depth = indent.reduce(0) { $1 == "\t" ? $0 + 4 - ($0 % 4) : $0 + 1 }
            let line = offset + 1
            let (title, checked) = stripMarker(trim)
            try validate(title, line: line)
            if let parent = previousIndent, depth > parent {
                // Daymark checklists have one level. Keep deeper steps in reading order.
                steps += 1
                guard steps <= 1_000 else { throw DaymarkError("Split this list into groups of up to 1,000 checklist steps.") }
                items[items.count - 1].steps.append(BatchStep(title: title, isDone: checked))
            } else {
                guard items.count < 200 else { throw DaymarkError("Split this list into groups of up to 200 tasks.") }
                previousIndent = depth
                items.append(BatchSource(line: line, title: title, checked: checked,
                                         shortcuts: shortcuts, projectID: projectID))
            }
        }
        try validate(items)
        return items
    }

    static func validate(_ items: [BatchSource]) throws {
        guard !items.isEmpty else { throw DaymarkError("Enter a task to review.") }
        let bytes = items.reduce(0) { subtotal, row in
            subtotal + row.title.utf8.count + row.steps.reduce(0) { $0 + $1.title.utf8.count }
        }
        guard bytes <= 524_288 else { throw DaymarkError("Keep the list under 512 KB.") }
        guard items.reduce(0, { $0 + $1.steps.count }) <= 1_000 else {
            throw DaymarkError("Split this list into groups of up to 1,000 checklist steps.")
        }
    }

    static func validate(_ title: String, line: Int) throws {
        guard !title.isEmpty, !title.contains("\0"), !title.contains(where: \.isNewline), title.count <= 8_192 else {
            throw DaymarkError("Give line \(line) a title of 1 to 8,192 characters on one line.")
        }
    }

    /// Treat a prefix as Markdown only when separated by whitespace. Retain
    /// +Project, a year such as 2027, and Markdown links like [x](…).
    static func stripMarker(_ text: Substring) -> (String, Bool) {
        var content = text
        let prefix = content.prefix(while: { !$0.isWhitespace })
        let digits = prefix.dropLast()
        let ordered = (1...9).contains(digits.count) && (prefix.last == "." || prefix.last == ")")
            && digits.utf8.allSatisfy { (48...57).contains($0) }
        if ordered || ["-", "+", "*", "•", "–"].contains(prefix) {
            content = content.dropFirst(prefix.count).drop(while: \.isWhitespace)
        }
        var checked = false
        for token in ["[ ]", "[x]", "[X]", "☑", "☑️", "☐", "☒", "✓", "✔", "✔️", "✅"] where content.hasPrefix(token) {
            let tail = content.dropFirst(token.count)
            if tail.isEmpty || tail.first?.isWhitespace == true {
                checked = token != "[ ]" && token != "☐"
                content = tail
            }
            break
        }
        return (content.trimmingCharacters(in: .whitespacesAndNewlines), checked)
    }
}
