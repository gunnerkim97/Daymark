import Foundation

public struct TableReport: Equatable, Sendable {
    public enum Problem: String, Codable, Equatable, Sendable, CaseIterable {
        case blankGroup, invalidDate, blankNumber, invalidNumber, invalidFilter
        public var title: String {
            switch self {
            case .blankGroup: return "Empty group"
            case .invalidDate: return "Invalid date"
            case .blankNumber: return "Missing value"
            case .invalidNumber: return "Invalid number"
            case .invalidFilter: return "Invalid filter value"
            }
        }
    }
    public struct Exclusion: Equatable, Identifiable, Sendable {
        public let id: Int
        public let problem: Problem
    }
    public struct Group: Equatable, Identifiable, Sendable {
        public let key: String
        public let value: Decimal
        public let records: [Int]
        public var id: String { key }
        public var text: String { TableReport.string(value) }
        public var amount: Double { NSDecimalNumber(decimal: value).doubleValue }
    }

    private struct Reduction {
        var records: [Int] = []
        var sum: Decimal = 0
        var least: Decimal?
        var most: Decimal?
        mutating func include(_ id: Int, _ number: Decimal) {
            records.append(id)
            sum += number
            least = min(least ?? number, number)
            most = max(most ?? number, number)
        }
        func result(_ statistic: TableQuery.Statistic) -> Decimal? {
            guard !records.isEmpty else { return nil }
            switch statistic {
            case .count: return Decimal(records.count)
            case .sum: return sum
            case .mean:
                var raw = sum / Decimal(records.count)
                var rounded = Decimal()
                NSDecimalRound(&rounded, &raw, 8, .plain)
                return rounded
            case .minimum: return least
            case .maximum: return most
            }
        }
    }

    public let query: TableQuery
    public let sourceID: UUID
    public let groups: [Group]
    public let included: [Int]
    public let excluded: [Exclusion]
    public let filtered: [Int]
    public let total: Decimal?
    public var rowCount: Int { included.count + excluded.count + filtered.count }
    public var negativeBound: Double { min(0, groups.map(\.amount).min() ?? 0) }
    public var positiveBound: Double { max(0, groups.map(\.amount).max() ?? 0) }

    public static func string(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }

    public init(source: TableSource, query: TableQuery) throws {
        try query.validate(columns: source.columns)
        self.query = query
        sourceID = source.id
        let groupIndex = try source.column(query.group)
        let measureIndex = try query.measure.map { try source.column($0) }
        let filterIndex = try query.filter.map { try source.column($0.column) }
        let threshold = query.filter.flatMap { query.mark.number($0.value) }
        var reduce = [String: Reduction]()
        var aggregate = Reduction()
        var errors = [Exclusion]()
        var filtered = [Int]()
        for (offset, row) in source.rows.enumerated() {
            let record = offset + 2
            if offset.isMultiple(of: 128) { try Task.checkCancellation() }
            guard row.count == source.columns.count else { throw DaymarkError("This table has an incomplete row.") }
            if let condition = query.filter, let index = filterIndex {
                let cell = row[index]
                let match: Bool
                switch condition.condition {
                case .contains: match = cell.range(of: condition.value, options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX")) != nil
                case .equals: match = cell == condition.value
                case .blank: match = cell.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                case .less, .greater:
                    guard let threshold, let number = query.mark.number(cell) else {
                        errors.append(.init(id: record, problem: .invalidFilter))
                        continue
                    }
                    match = condition.condition == .greater ? number > threshold : number < threshold
                }
                if !match { filtered.append(record); continue }
            }
            let key: String
            let raw = row[groupIndex]
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append(.init(id: record, problem: .blankGroup))
                continue
            }
            if query.grouping == .value { key = raw }
            else if let date = query.dateGroup(raw) { key = date }
            else { errors.append(.init(id: record, problem: .invalidDate)); continue }
            let amount: Decimal
            if let index = measureIndex {
                let cell = row[index]
                guard let numeric = query.mark.number(cell) else {
                    let missing = cell.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    errors.append(.init(id: record, problem: missing ? .blankNumber : .invalidNumber))
                    continue
                }
                amount = numeric
            } else { amount = 1 }
            reduce[key, default: Reduction()].include(record, amount)
            aggregate.include(record, amount)
        }
        self.filtered = filtered
        included = aggregate.records
        total = aggregate.result(query.statistic)
        excluded = errors
        groups = reduce.compactMap { pair -> Group? in
            guard let amount = pair.value.result(query.statistic) else { return nil }
            return Group(key: pair.key, value: amount, records: pair.value.records)
        }.sorted { first, second in
            if query.grouping != .value || first.value == second.value { return first.key < second.key }
            return first.value > second.value
        }
    }

    public struct Shift: Equatable, Identifiable, Sendable {
        public let key: String
        public let before: Decimal?
        public let after: Decimal?
        public var id: String { key }
        public var difference: Decimal? {
            guard let before, let after else { return nil }
            return after - before
        }
    }

    public func changes(from previous: TableReport) throws -> [Shift] {
        guard query == previous.query else { throw DaymarkError("Apply the same question to both versions.") }
        let prior = Dictionary(uniqueKeysWithValues: previous.groups.map { ($0.key, $0.value) })
        let next = Dictionary(uniqueKeysWithValues: groups.map { ($0.key, $0.value) })
        return Set(prior.keys).union(next.keys).sorted().compactMap { key in
            guard prior[key] != next[key] else { return nil }
            return Shift(key: key, before: prior[key], after: next[key])
        }
    }
}
