import Foundation

/// Walk grapheme clusters once. Parse only an explicit grammar. Unknown
/// notation still occupies a place in the passage, so it cannot shift a match
/// unnoticed by disappearing from the review.
struct FigureScanner {
    private let text: [Character]
    private let offsets: [Int]
    private var cursor = 0
    private var end: Int { text.count }
    private var current: Character? { cursor < end ? text[cursor] : nil }

    private struct UnitRule {
        let family: FigureUnit
        let factor: UInt64
        let korean: Bool
        init(_ family: FigureUnit, _ factor: UInt64 = 1, _ korean: Bool = false) {
            self.family = family
            self.factor = factor
            self.korean = korean
        }
    }
    private static let units: [String: UnitRule] = [
        "부": .init(.copies, 1, true), "copy": .init(.copies), "copies": .init(.copies),
        "장": .init(.sheets, 1, true), "sheet": .init(.sheets), "sheets": .init(.sheets),
        "쪽": .init(.pages, 1, true), "page": .init(.pages), "pages": .init(.pages),
        "개": .init(.pieces, 1, true), "piece": .init(.pieces), "pieces": .init(.pieces),
        "명": .init(.people, 1, true), "person": .init(.people), "people": .init(.people),
        "mm": .init(.length), "cm": .init(.length, 10), "m": .init(.length, 1_000),
        "km": .init(.length, 1_000_000), "g": .init(.weight), "kg": .init(.weight, 1_000)
    ]
    private static let suffixes: Set<String> = [
        "은", "는", "이", "가", "의", "을", "를", "에", "에게", "과", "와", "로", "으로", "도",
        "입니다", "입니다만", "이다", "였다", "이었다"
    ]
    private static let qualifications: Set<String> = [
        "약", "대략", "이상", "이하", "미만", "초과", "최대", "최소", "가량", "정도", "쯤", "내외",
        "about", "approximately", "around", "roughly", "over", "under", "least", "most", "almost",
        "between", "approx", "nearly", "than", "minimum", "maximum", "some", "estimated", "circa",
        "rough", "approximate", "each", "per", "각각", "각", "당", "씩", "마다", "부터", "까지"
    ]
    private static let digits = Set("0123456789")
    private static let powers: [Character: UInt64] = ["천": 1_000, "만": 10_000, "억": 100_000_000]
    private static let unsafeSigns = Set("+-−±×÷%=~〜～–—<>≤≥#＠$€£₩¥/@:⁄∕^*≈…‒‐‑﹘﹣－＋∼≃≅⋅")
    private static let groupPunctuation = Set(",.，．’'٬٫")
    private static let bridges: Set<String> = [
        "x", "by", "to", "through", "or", "until", "from", "and up to", "up to", "thru", "till", "이상", "에서", "부터", "내지", "또는"
    ]

    init(_ line: String) {
        text = Array(line)
        var widths = [0]
        widths.reserveCapacity(text.count + 1)
        for ch in text { widths.append(widths[widths.count - 1] + ch.utf16.count) }
        offsets = widths
    }

    private static func numeric(_ ch: Character) -> Bool {
        ch.isNumber || ch.unicodeScalars.contains { $0.properties.numericType == .decimal }
    }
    private func skip(_ start: Int) -> Int {
        var index = start
        while index < end, text[index].isWhitespace { index += 1 }
        return index
    }
    private func key(_ a: Int, _ b: Int) -> String { String(text[a..<b]).precomposedStringWithCanonicalMapping }
    private func wordEnd(_ start: Int) -> Int {
        var i = start
        while i < end && text[i].isLetter { i += 1 }
        return i
    }

    /// A blocked expression remains visible as written even if none of its
    /// digits can be safely converted. Its neighboring numbers are reviewed
    /// independently unless a range or arithmetic operator connects them.
    mutating func read(lineNumber: Int, start: Int, offset: Int) throws -> [FigureOccurrence] {
        var items = [FigureOccurrence]()
        var previousEnd = 0, previousStart = 0, fragments = 0
        let directional = text.contains { character in
            let emoji = character.unicodeScalars.contains { $0.properties.isEmoji && $0.properties.numericType == nil }
            return character.unicodeScalars.contains { scalar in
                if emoji && [0x200d, 0xfe0e, 0xfe0f].contains(scalar.value) { return false }
                return scalar.properties.isDefaultIgnorableCodePoint ||
                    (scalar.properties.generalCategory == .control && !scalar.properties.isWhitespace)
            }
        }
        while let ch = current {
            guard Self.numeric(ch) else { cursor += 1; continue }
            guard offset + items.count < FigurePassage.maxFigures, fragments < FigurePassage.maxFigures else {
                throw DaymarkError("Check up to 160 figures at once. Split a longer passage into sections.")
            }
            fragments += 1
            var lower = cursor
            var caution: FigureCaution?
            let amount = quantity(caution: &caution)
            // Any unsupported token must make forward progress.
            cursor = max(lower + 1, cursor)
            let upper = cursor
            if let marker = prefixProblem(at: lower) { caution = marker }
            if let marker = suffixProblem(at: upper) { caution = marker }
            if !items.isEmpty {
                let gap = String(text[previousEnd..<lower]).trimmingCharacters(in: .whitespaces).lowercased()
                let previous = items[items.count - 1].amount
                let joined = gap.isEmpty && (previousEnd == lower || previous == nil)
                let arithmetic = !gap.isEmpty && gap.allSatisfy { Self.unsafeSigns.contains($0) }
                let ambiguous = previous == nil && (["and", "또", "부터"].contains(gap) ||
                    (!gap.isEmpty && gap.allSatisfy { Self.groupPunctuation.contains($0) }))
                let compound = gap.isEmpty && previous?.unit == amount?.unit &&
                    previous?.unitWord != amount?.unitWord && previous?.unit.translation == nil
                if arithmetic || ambiguous || compound || Self.bridges.contains(gap) || previousEnd == lower {
                    // A range or date is one unresolved expression. Keeping
                    // its exact span together prevents each endpoint from
                    // shifting every subsequent suggestion by one place.
                    items.removeLast()
                    lower = previousStart
                    caution = .joined
                } else if joined {
                    items[items.count - 1].manual(.joined)
                    caution = .joined
                }
            }
            if directional { caution = .unsupported }
            let range = NSRange(location: offsets[lower] + start, length: offsets[upper] - offsets[lower])
            items.append(FigureOccurrence(id: offset + items.count, line: lineNumber, ordinalInLine: items.count,
                                          literal: String(text[lower..<upper]), range: range,
                                          amount: caution == nil ? amount : nil, caution: caution))
            previousStart = lower
            previousEnd = upper
        }
        return items
    }

    private func prefixProblem(at index: Int) -> FigureCaution? {
        guard index > 0 else { return nil }
        let attached = text[index - 1]
        if attached.isLetter || attached == "_" { return .joined }
        if Self.groupPunctuation.contains(attached) { return .notInteger }
        var end = index
        while end > 0, text[end - 1].isWhitespace { end -= 1 }
        guard end > 0 else { return nil }
        if (Self.unsafeSigns.contains(text[end - 1]) && text[end - 1] != ":") ||
            text[end - 1].unicodeScalars.contains(where: { $0.properties.generalCategory == .currencySymbol }) {
            return .notInteger
        }
        if end == index && text[end - 1] == ":" && end > 1 && Self.numeric(text[end - 2]) { return .joined }
        if text[end - 1] == "." { end -= 1 }
        var start = end
        while start > 0, text[start - 1].isLetter { start -= 1 }
        let preceding = key(start, end).lowercased()
        if Self.qualifications.contains(preceding) { return .approximate }
        if preceding == "to" {
            while start > 0, text[start - 1].isWhitespace { start -= 1 }
            var prior = start
            while prior > 0, text[prior - 1].isLetter { prior -= 1 }
            if key(prior, start).lowercased() == "up" { return .approximate }
        }
        if ["minus", "negative", "plus", "half", "마이너스", "플러스"].contains(preceding) { return .notInteger }
        return nil
    }

    private func suffixProblem(at index: Int) -> FigureCaution? {
        let next = skip(index)
        guard next < end else { return nil }
        if Self.unsafeSigns.contains(text[next]) && text[next] != ":" { return .joined }
        if index == next && (Self.numeric(text[next]) || text[next] == "_") { return .joined }
        let following = key(next, wordEnd(next)).lowercased()
        if Self.units[following] != nil || ["thousand", "million", "billion"].contains(following) { return .multiplier }
        if Self.qualifications.contains(following) { return .approximate }
        if ["per", "each", "square", "squared", "cubic", "당"].contains(following) { return .joined }
        return nil
    }

    /// An integer may contain ASCII three-digit comma groups. Decimal
    /// punctuation, zero-padded identifiers and lookalike digits are unsafe.
    private mutating func integer(_ caution: inout FigureCaution?) -> UInt64 {
        let first = cursor
        var n: UInt64 = 0, group = 0, grouped = false
        while let character = current {
            if Self.numeric(character) {
                if Self.digits.contains(character), let digit = character.wholeNumberValue {
                    let (scaled, overflow) = n.multipliedReportingOverflow(by: 10)
                    let (added, excessive) = scaled.addingReportingOverflow(UInt64(digit))
                    if overflow || excessive { caution = .overflow }
                    n = added
                } else { caution = .unsupported }
                group += 1
                cursor += 1
            } else if Self.groupPunctuation.contains(character),
                      cursor + 1 < end, Self.numeric(text[cursor + 1]) {
                if character != "," { caution = .notInteger }
                else if (grouped && group != 3) || (!grouped && !(1...3).contains(group)) {
                    caution = .notation
                }
                grouped = true
                group = 0
                cursor += 1
            } else {
                break
            }
        }
        if grouped && group != 3 && caution == nil { caution = .notation }
        if text[first] == "0" && cursor - first > 1 && caution == nil { caution = .notation }
        return n
    }

    private mutating func quantity(caution: inout FigureCaution?) -> FigureAmount? {
        var terms = [String](), sum: UInt64 = 0, previous: UInt64?
        var englishPower = false
        while let ch = current, Self.numeric(ch) {
            let n = integer(&caution)
            let next = skip(cursor)
            var factor: UInt64 = 1
            if next < end, let scale = Self.powers[text[next]] {
                factor = scale
                cursor = next + 1
            } else if next > cursor, next < end {
                let wordLimit = wordEnd(next)
                let word = key(next, wordLimit)
                if let scale = ["thousand": UInt64(1_000), "million": 1_000_000, "billion": 1_000_000_000][word] {
                    if previous != nil { caution = .multiplier }
                    factor = scale
                    englishPower = true
                    cursor = wordLimit
                }
            }
            let (part, productOverflow) = n.multipliedReportingOverflow(by: factor)
            let (total, sumOverflow) = sum.addingReportingOverflow(part)
            if let previous, factor >= previous || part >= previous || n == 0 { caution = .multiplier }
            if factor > 1 && n == 0 { caution = .multiplier }
            if productOverflow || sumOverflow { caution = .overflow }
            sum = total
            if caution == nil {
                let number = FigureAmount.format(n)
                terms.append(factor == 1 ? number : "\(number) × \(FigureAmount.format(factor))")
            }
            previous = factor
            let after = skip(cursor)
            if factor == 1 || after == end || !Self.numeric(text[after]) { break }
            if englishPower { caution = .multiplier }
            cursor = after
        }
        let wordStart = skip(cursor)
        let wordLimit = wordEnd(wordStart)
        let entire = key(wordStart, wordLimit)
        let rule: UnitRule?
        if let known = Self.units[entire] {
            rule = known
            cursor = wordLimit
        } else {
            // Metric symbols are case-sensitive. Only English count nouns
            // admit ordinary capitalization. Hangul particles stay outside
            // the highlighted value so a correction preserves the grammar.
            let folded = entire.lowercased()
            if let known = Self.units[folded], known.family.translation != nil {
                rule = known
                cursor = wordLimit
            } else {
                let boundary = (1...min(3, max(1, wordLimit - wordStart))).first { width in
                    guard wordStart + width < wordLimit,
                          Self.units[key(wordStart, wordStart + width)] != nil else { return false }
                    return Self.suffixes.contains(key(wordStart + width, wordLimit))
                }
                if let boundary {
                    cursor = wordStart + boundary
                    rule = Self.units[key(wordStart, cursor)]
                } else {
                    if caution == nil {
                        if let first = entire.first, "십백천만억조".contains(first) {
                            caution = .multiplier
                        } else if entire.isEmpty || wordStart != cursor {
                            caution = .noUnit
                        } else { caution = .unsupported }
                    }
                    if !entire.isEmpty && !Self.bridges.contains(folded) &&
                        !["and", "x", "or"].contains(folded) {
                        cursor = wordLimit
                    }
                    return nil
                }
            }
        }
        guard let rule, caution == nil else { return nil }
        let (value, overflow) = sum.multipliedReportingOverflow(by: rule.factor)
        if overflow { caution = .overflow; return nil }
        let unit = String(text[wordStart..<cursor])
        let expression = terms.joined(separator: " + ")
        let normalized = FigureAmount.format(value)
        let arithmetic: String
        if rule.factor != 1 {
            let left = terms.count == 1 ? expression : "(\(expression))"
            arithmetic = "\(left) × \(FigureAmount.format(rule.factor)) = \(normalized) \(rule.family.base)"
        } else if terms.count > 1 || (previous ?? 1) > 1 {
            arithmetic = "\(expression) = \(normalized) \(unit)"
        } else {
            arithmetic = "\(normalized) \(unit)"
        }
        return FigureAmount(unit: rule.family, value: value, unitWord: unit, arithmetic: arithmetic,
                            koreanCount: rule.korean)
    }
}
