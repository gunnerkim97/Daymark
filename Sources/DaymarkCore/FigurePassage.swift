import Foundation

/// A conversion table deliberately small enough for an editor to inspect.
/// Count words may be cross-language equivalents only within one review.
public enum FigureUnit: String, CaseIterable, Codable, Sendable, Hashable {
    case length, weight, copies, sheets, pages, pieces, people

    public var base: String {
        switch self {
        case .length: "mm"
        case .weight: "g"
        default: rawValue
        }
    }

    public var translation: String? {
        switch self {
        case .copies: "부 = copies"
        case .sheets: "장 = sheets"
        case .pages: "쪽 = pages"
        case .pieces: "개 = pieces"
        case .people: "명 = people"
        default: nil
        }
    }
}

public struct FigureAmount: Equatable, Sendable {
    public let unit: FigureUnit
    public let value: UInt64
    public let unitWord: String
    public let arithmetic: String
    let koreanCount: Bool

    public var formatted: String { "\(Self.format(value)) \(unit.base)" }
    public static func format(_ n: UInt64) -> String {
        n.formatted(.number.locale(Locale(identifier: "en_US")).grouping(.automatic))
    }

    public func bridge(to other: Self) -> FigureUnit? {
        guard other.unit == unit, unit.translation != nil, koreanCount != other.koreanCount else { return nil }
        return unit
    }
}

public enum FigureCaution: String, Sendable, Equatable {
    case unsupported, notation, notInteger, joined, multiplier, overflow, noUnit, approximate

    public var explanation: String {
        switch self {
        case .unsupported: "Use plain digits and one of the listed units."
        case .notation: "Check the thousands separators and any leading zero."
        case .notInteger: "Decimals, fractions, signs and percentages need a manual check."
        case .joined: "Check this date, range, identifier or combined expression as written."
        case .multiplier: "Check the multipliers. Use descending groups with explicit digits."
        case .overflow: "This number or conversion exceeds exact 64-bit arithmetic."
        case .noUnit: "Add an explicit unit or check the figure by hand."
        case .approximate: "Check the qualifier. A limit or estimate can change the meaning."
        }
    }
}

public struct FigureOccurrence: Identifiable, Equatable, Sendable {
    public let id: Int
    public let line: Int
    public let ordinalInLine: Int
    public let literal: String
    public let range: NSRange
    public internal(set) var amount: FigureAmount?
    public internal(set) var caution: FigureCaution?

    mutating func manual(_ reason: FigureCaution) {
        amount = nil
        caution = reason
    }
}

public struct FigurePassage: Sendable {
    public static let maxLength = 12_000
    public static let maxFigures = 160
    public let text: String
    public let lines: [String]
    public let items: [FigureOccurrence]

    public init(_ text: String) throws {
        guard text.utf8.count <= 40_000, text.utf16.count <= Self.maxLength, !text.contains("\0") else {
            throw DaymarkError("Use up to 12,000 UTF-16 units and 40,000 bytes per passage. Remove any NUL characters.")
        }
        self.text = text
        self.lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var parsed = [FigureOccurrence]()
        var cursor = 0, lineStart = text.startIndex
        for (number, line) in lines.enumerated() {
            var scanner = FigureScanner(line)
            let next = try scanner.read(lineNumber: number + 1, start: cursor, offset: parsed.count)
            parsed.append(contentsOf: next)
            let end = text.index(lineStart, offsetBy: line.count)
            if end < text.endIndex {
                lineStart = text.index(after: end)
                cursor += line.utf16.count + text[end].utf16.count
            }
        }
        self.items = parsed
    }

    /// Positions are zero-based UTF-16 offsets, matching AppKit. A selection
    /// identifies an occurrence only when it touches exactly one quantity.
    public func occurrence(at selection: NSRange) -> FigureOccurrence? {
        guard selection.location >= 0, selection.location <= text.utf16.count, selection.length >= 0,
              selection.length <= text.utf16.count - selection.location else { return nil }
        let hits = items.filter { item in
            selection.length == 0 ? NSLocationInRange(selection.location, item.range) :
                NSIntersectionRange(selection, item.range).length > 0
        }
        return hits.count == 1 ? hits.first : nil
    }

    public func replacing(_ item: FigureOccurrence, with value: String) throws -> String {
        guard items.indices.contains(item.id), items[item.id] == item,
              let location = Range(item.range, in: text),
              text[location].utf8.elementsEqual(item.literal.utf8) else {
            throw DaymarkError("This selection changed. Pick the current occurrence.")
        }
        var copy = text
        copy.replaceSubrange(location, with: value)
        return copy
    }

    /// Retain decisions only for byte-identical lines occurring once on
    /// both sides of a change. Repeated wording is intentionally ambiguous.
    func preservedIndices(in newer: Self) -> [Int: Int] {
        if text.utf8.elementsEqual(newer.text.utf8) {
            return Dictionary(uniqueKeysWithValues: items.indices.map { ($0, $0) })
        }
        let old = Dictionary(grouping: lines.indices, by: { Data(lines[$0].utf8) })
        let next = Dictionary(grouping: newer.lines.indices, by: { Data(newer.lines[$0].utf8) })
        let lookup = Dictionary(grouping: newer.items, by: \.line)
        var kept = [Int: Int]()
        for item in items {
            let key = Data(lines[item.line - 1].utf8)
            guard old[key]?.count == 1, let matches = next[key], matches.count == 1,
                  let row = lookup[matches[0] + 1], row.indices.contains(item.ordinalInLine) else { continue }
            let same = row[item.ordinalInLine]
            guard same.literal.utf8.elementsEqual(item.literal.utf8), same.amount == item.amount,
                  same.caution == item.caution else { continue }
            kept[item.id] = same.id
        }
        return kept
    }
}
