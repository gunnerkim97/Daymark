import Foundation

/// Keep the original terminator. Joining each payload and terminator in order
/// reproduces the captured bytes, including a BOM, CRLF and a missing final LF.
public struct WatchLine: Sendable, Equatable {
    public let number: Int
    public let text: String
    public let ending: String
    public let range: NSRange

    public var endingLabel: String {
        switch ending {
        case "\n": return "LF"
        case "\r\n": return "CRLF"
        case "\r": return "CR"
        case "\u{0085}": return "NEL"
        case "\u{2028}": return "LS"
        case "\u{2029}": return "PS"
        case "\u{000B}": return "VT"
        case "\u{000C}": return "FF"
        default: return "No ending"
        }
    }

    public static let lineLimit = 2_000
    public static let widthLimit = 12_288

    static func read(_ body: String) throws -> [Self] {
        var lines = [Self]()
        var location = 0
        var start = body.startIndex
        func append(_ until: String.Index, ending: String) throws {
            guard lines.count < lineLimit else {
                throw DaymarkError("Choose a shorter document with at most 2,000 lines.")
            }
            let text = String(body[start..<until])
            guard text.utf8.count <= widthLimit else {
                throw DaymarkError("Line \(lines.count + 1) is over 12 KiB. Split long lines before comparing.")
            }
            let length = text.utf16.count + ending.utf16.count
            lines.append(Self(number: lines.count + 1, text: text, ending: ending,
                              range: NSRange(location: location, length: length)))
            location += length
        }
        for i in body.indices where body[i].isNewline {
            try append(i, ending: String(body[i]))
            start = body.index(after: i)
        }
        if start < body.endIndex { try append(body.endIndex, ending: "") }
        return lines
    }
}

/// The persisted line map belongs to a single immutable pair of snapshots.
/// Reviews use its indices, even after the comparison algorithm changes.
public struct WatchChange: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case title, address, added, removed, edited, moved, endings
    }

    public struct Pair: Codable, Sendable, Equatable {
        public let left: Int
        public let right: Int
    }

    public let kind: Kind
    /// Zero-based indices into the old and new documents, never UI line numbers.
    public let left: Int?
    public let right: Int?
    public let repeated: Bool
    public let endings: [Pair]?

    init(_ kind: Kind, left: Int? = nil, right: Int? = nil,
         repeated: Bool = false, endings: [Pair]? = nil) {
        self.kind = kind
        self.left = left
        self.right = right
        self.repeated = repeated
        self.endings = endings
    }

    public var label: String {
        switch kind {
        case .title: return "Title changed"
        case .address: return "Source URL changed"
        case .added: return "Added"
        case .removed: return "Removed"
        case .edited: return "Edited"
        case .moved: return "Reordered"
        case .endings: return "Line endings"
        }
    }
}

enum WatchDiff {
    /// Intern exact bytes once. Swift String equality folds canonically
    /// equivalent Unicode and would conceal some changes in Korean text.
    static func compare(_ before: [WatchLine], _ after: [WatchLine]) throws -> [WatchChange] {
        guard before.count <= WatchLine.lineLimit, after.count <= WatchLine.lineLimit else {
            throw DaymarkError("Choose a shorter document with at most 2,000 lines.")
        }
        var ids = [Data: Int]()
        func key(_ line: WatchLine) -> Int {
            let data = Data(line.text.utf8)
            if let value = ids[data] { return value }
            let value = ids.count
            ids[data] = value
            return value
        }
        let a = before.map(key), b = after.map(key)
        let anchors = try matching(a, b)
        var leftCounts = [Int](repeating: 0, count: ids.count)
        var rightCounts = leftCounts
        var positions = [Int: Int]()
        for i in a { leftCounts[i] += 1 }
        for (j, id) in b.enumerated() { rightCounts[id] += 1; positions[id] = j }
        func repeated(_ id: Int) -> Bool { leftCounts[id] > 1 || rightCounts[id] > 1 }

        // Only pair unmatched, globally unique, nonblank lines as reorders.
        // Identical repeated lines do not have a reliable identity.
        let kept = Set(anchors.map(\.left))
        var moves = [Int: Int]()
        for (i, id) in a.enumerated() where !kept.contains(i) && !repeated(id) {
            if let j = positions[id], !before[i].text.allSatisfy(\.isWhitespace) { moves[j] = i }
        }
        let moved = Set(moves.values)
        var results = [WatchChange]()
        var endingPairs = [WatchChange.Pair]()
        var l = 0, r = 0
        for anchor in anchors + [.init(left: a.count, right: b.count)] {
            try Task.checkCancellation()
            let old = (l..<anchor.left).filter { !moved.contains($0) }
            let fresh = (r..<anchor.right).filter { moves[$0] == nil }
            // Only align replacements by position in equal-sized gaps.
            // Unequal gaps are separate insertions and deletions.
            var pairs = [Int: Int]()
            if old.count == fresh.count {
                for (i, j) in zip(old, fresh) where !repeated(a[i]) && !repeated(b[j]) {
                    pairs[j] = i
                }
            }
            let paired = Set(pairs.values)
            for i in old where !paired.contains(i) {
                results.append(.init(.removed, left: i, repeated: repeated(a[i])))
            }
            for j in r..<anchor.right {
                if let i = moves[j] {
                    results.append(.init(.moved, left: i, right: j))
                } else if let i = pairs[j] {
                    results.append(.init(.edited, left: i, right: j))
                } else {
                    results.append(.init(.added, right: j, repeated: repeated(b[j])))
                }
            }
            if anchor.left < a.count && before[anchor.left].ending != after[anchor.right].ending {
                endingPairs.append(anchor)
            }
            l = anchor.left + 1
            r = anchor.right + 1
        }
        if !endingPairs.isEmpty {
            results.append(.init(.endings, left: endingPairs[0].left, right: endingPairs[0].right,
                                 repeated: endingPairs.contains { repeated(a[$0.left]) }, endings: endingPairs))
        }
        return results
    }

    /// Bounded longest common subsequence. 2,001² UInt16 cells fit in 8 MiB.
    /// Stable tie-breaking makes the same two files produce the same line map.
    private static func matching(_ a: [Int], _ b: [Int]) throws -> [WatchChange.Pair] {
        let stride = b.count + 1
        var lengths = [UInt16](repeating: 0, count: (a.count + 1) * stride)
        for i in a.indices {
            try Task.checkCancellation()
            let row = i * stride
            for j in b.indices {
                let index = row + j
                lengths[index + stride + 1] = a[i] == b[j]
                    ? lengths[index] + 1
                    : max(lengths[index + 1], lengths[index + stride])
            }
        }
        var i = a.count, j = b.count
        var matches = [WatchChange.Pair]()
        while i > 0 && j > 0 {
            let index = i * stride + j
            if a[i - 1] == b[j - 1] {
                i -= 1
                j -= 1
                matches.append(.init(left: i, right: j))
            } else if lengths[index - stride] > lengths[index - 1] {
                i -= 1
            } else { j -= 1 }
        }
        return matches.reversed()
    }
}

/// Grapheme-safe common prefix and suffix for compact, selectable emphasis.
/// Equality still compares the original UTF-8 bytes.
public struct WatchEmphasis: Sendable, Equatable {
    public let prefix: String
    public let changed: String
    public let suffix: String

    public init(_ text: String, beside other: String) {
        let a = Array(text), b = Array(other)
        func same(_ x: Character, _ y: Character) -> Bool { String(x).utf8.elementsEqual(String(y).utf8) }
        var start = 0, trailing = 0
        let length = min(a.count, b.count)
        while start < length && same(a[start], b[start]) { start += 1 }
        while trailing < length - start && same(a[a.count - 1 - trailing], b[b.count - 1 - trailing]) {
            trailing += 1
        }
        // The whole quantity is the useful unit when one digit changes.
        // Emphasize 120 → 180, including the digits shared by both strings.
        if start < a.count - trailing || start < b.count - trailing {
            func digit(_ values: [Character], at index: Int) -> Bool {
                values.indices.contains(index) && values[index].isNumber
            }
            if digit(a, at: start) || digit(b, at: start) {
                while start > 0 && a[start - 1].isNumber { start -= 1 }
            }
            if digit(a, at: a.count - trailing - 1) || digit(b, at: b.count - trailing - 1) {
                while trailing > 0 && a[a.count - trailing].isNumber { trailing -= 1 }
            }
        }
        prefix = String(a.prefix(start))
        changed = String(a[start..<(a.count - trailing)])
        suffix = String(a.suffix(trailing))
    }
}
