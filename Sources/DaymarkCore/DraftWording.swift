import Foundation

/// A literal passage between two protected details. The original strings
/// remain authoritative when copying. Highlights are presentation only.
public struct DraftWording: Equatable, Sendable {
    public struct Span: Equatable, Sendable {
        public let text: String
        public let changed: Bool
    }
    public let before: [Span]
    public let after: [Span]

    /// Keep spaces and punctuation so even a punctuation-only edit remains
    /// visible. Trim equal edges before a bounded longest-common-subsequence
    /// pass. For wholesale rewrites, highlight the entire different middle.
    init(_ before: String, _ after: String) {
        let a = Self.tokens(before)
        let b = Self.tokens(after)
        var left = 0, pastA = a.count, pastB = b.count
        while left < min(pastA, pastB), a[left].utf8.elementsEqual(b[left].utf8) { left += 1 }
        while left < min(pastA, pastB), a[pastA - 1].utf8.elementsEqual(b[pastB - 1].utf8) {
            pastA -= 1
            pastB -= 1
        }
        var deleted = Set(left..<pastA)
        var inserted = Set(left..<pastB)
        let m = pastA - left, n = pastB - left
        if m > 0, n > 0, (m + 1) * (n + 1) <= 24_000 {
            let width = n + 1
            var grid = [Int](repeating: 0, count: (m + 1) * width)
            for i in 1...m {
                for j in 1...n {
                    let index = i * width + j
                    if a[left + i - 1].utf8.elementsEqual(b[left + j - 1].utf8) {
                        grid[index] = grid[index - width - 1] + 1
                    } else {
                        grid[index] = max(grid[index - width], grid[index - 1])
                    }
                }
            }
            var i = m, j = n
            while i > 0 && j > 0 {
                let index = i * width + j
                if grid[index] == grid[index - width] { i -= 1 }
                else if grid[index] == grid[index - 1] { j -= 1 }
                else {
                    i -= 1
                    j -= 1
                    deleted.remove(left + i)
                    inserted.remove(left + j)
                }
            }
        }
        self.before = Self.spans(a, changes: deleted)
        self.after = Self.spans(b, changes: inserted)
    }

    private static func tokens(_ value: String) -> [Substring] {
        var result = [Substring]()
        var start = value.startIndex
        var previous: Int?
        for index in value.indices {
            let c = value[index]
            let kind = c.isLetter || c.isNumber ? 1 : c.isWhitespace ? 2 : 3
            if index > start, previous != kind || kind == 3 {
                result.append(value[start..<index])
                start = index
            }
            previous = kind
        }
        if start < value.endIndex { result.append(value[start...]) }
        return result
    }

    private static func spans(_ tokens: [Substring], changes: Set<Int>) -> [Span] {
        var spans = [Span]()
        var buffer = ""
        var changed = false
        for (index, token) in tokens.enumerated() {
            let mark = changes.contains(index)
            if mark != changed, !buffer.isEmpty {
                spans.append(Span(text: buffer, changed: changed))
                buffer = ""
            }
            buffer.append(contentsOf: token)
            changed = mark
        }
        if !buffer.isEmpty { spans.append(Span(text: buffer, changed: changed)) }
        return spans
    }
}
