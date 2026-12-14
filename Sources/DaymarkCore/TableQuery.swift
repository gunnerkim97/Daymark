import Foundation

/// Explicit, reproducible choices. Group labels stay textual unless the
/// reviewer requests an ISO calendar grouping. Row numbers begin at two.
public struct TableQuery: Codable, Equatable, Sendable {
    public enum Grouping: String, Codable, CaseIterable, Sendable {
        case value, day, month, year
        public var title: String {
            switch self {
            case .value: return "Exact text"
            case .day: return "Day"
            case .month: return "Month"
            case .year: return "Year"
            }
        }
    }
    public enum Statistic: String, Codable, CaseIterable, Sendable {
        case count, sum, mean, minimum, maximum
        public var title: String { self == .count ? "Count rows" : self.rawValue.capitalized }
    }
    public enum DecimalMark: String, Codable, CaseIterable, Sendable {
        case point, comma
        public var title: String { self == .point ? "1.25" : "1,25" }
        public func number(_ value: String) -> Decimal? {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.utf8.count <= 22 else { return nil }
            var buffer = [UInt8]()
            var fraction = false
            var before = 0, after = 0
            for (index, byte) in text.utf8.enumerated() {
                if byte >= 48 && byte <= 57 {
                    if fraction { after += 1 } else { before += 1 }
                    buffer.append(byte)
                } else if index == 0 && (byte == 45 || byte == 43) {
                    if byte == 45 { buffer.append(byte) }
                } else if byte == (self == .point ? 46 : 44), !fraction, before > 0 {
                    fraction = true
                    buffer.append(46)
                } else { return nil }
            }
            guard before > 0, before <= 12, after <= 8, !fraction || after > 0 else { return nil }
            return Decimal(string: String(decoding: buffer, as: UTF8.self), locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    public enum Condition: String, CaseIterable, Codable, Sendable {
        case equals, contains, blank, greater, less
        public var title: String {
            switch self {
            case .equals: return "is"
            case .contains: return "contains"
            case .blank: return "is blank"
            case .greater: return "is above"
            case .less: return "is below"
            }
        }
        public var numeric: Bool { self == .greater || self == .less }
    }

    public struct Filter: Codable, Equatable, Sendable {
        public var column: String
        public var condition: Condition
        public var value: String

        public init(column: String, condition: Condition, value: String = "") {
            self.column = column
            self.condition = condition
            self.value = value
        }
    }

    public var group: String
    public var grouping: Grouping
    public var statistic: Statistic
    public var measure: String?
    public var mark: DecimalMark
    public var filter: Filter?

    public init(group: String, grouping: Grouping = .value, statistic: Statistic = .count, measure: String? = nil,
                mark: DecimalMark = .point, filter: Filter? = nil) {
        self.group = group
        self.grouping = grouping
        self.statistic = statistic
        self.measure = measure
        self.mark = mark
        self.filter = filter
    }

    public var title: String {
        let value = statistic == .count ? "Rows" : "\(statistic.title) of \(measure ?? "values")"
        let level = grouping == .value ? group : "\(group) (\(grouping.title.lowercased()))"
        return "\(value) by \(level)"
    }
    public var details: String? {
        guard let filter else { return nil }
        let phrase = "\(filter.column) \(filter.condition.title)"
        return filter.condition == .blank ? phrase : "\(phrase) “\(filter.value)”"
    }

    public func validate(columns: [String]) throws {
        guard columns.contains(group), statistic == .count ? measure == nil : columns.contains(measure ?? "") else {
            throw DaymarkError("Choose a grouping column and a measure for numeric summaries.")
        }
        if let filter {
            guard columns.contains(filter.column), filter.value.utf8.count <= 600,
                  filter.condition == .blank ? filter.value.isEmpty : !filter.value.isEmpty else {
                throw DaymarkError("Choose a filter column and a short value. Use “is blank” to find empty cells.")
            }
            if filter.condition.numeric && mark.number(filter.value) == nil {
                throw DaymarkError("Check the decimal mark. Enter the filter number without currency or thousands separators.")
            }
        }
    }

    /// Strict Gregorian dates only. Do not guess day/month order or use a
    /// system calendar that could silently normalize a non-existent date.
    func dateGroup(_ cell: String) -> String? {
        let bytes = Array(cell.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
        func digits(_ range: Range<Int>) -> Int? {
            var value = 0
            for i in range {
                guard (48...57).contains(bytes[i]) else { return nil }
                value = value * 10 + Int(bytes[i] - 48)
            }
            return value
        }
        guard let y = digits(0..<4), let m = digits(5..<7), let d = digits(8..<10), y >= 1, (1...12).contains(m) else { return nil }
        let leap = y.isMultiple(of: 400) || (y.isMultiple(of: 4) && !y.isMultiple(of: 100))
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...days[m-1]).contains(d) else { return nil }
        switch grouping {
        case .year: return String(cell.prefix(4))
        case .month: return String(cell.prefix(7))
        default: return cell
        }
    }
}
