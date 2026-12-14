import Foundation

public struct TransformResult: Sendable {
    public enum Caution: String, Encodable, Sendable {
        case missing, formula, split
        public var title: String {
            switch self {
            case .missing: return "Missing value"
            case .formula: return "Formula risk"
            case .split: return "Line or tab"
            }
        }
        public var reason: String {
            switch self {
            case .missing: return "A required field is blank or has no matching part."
            case .formula: return "A spreadsheet could read this value as a formula."
            case .split: return "A line break, tab or control character could split this value across cells."
            }
        }
    }

    public struct Row: Identifiable, Sendable, Encodable {
        public let record: Int
        public let value: String?
        public let missing: [String]
        public let caution: Caution?
        public let corrected: Bool
        public fileprivate(set) var duplicate: Bool
        public var id: Int { record }
    }

    public let rows: [Row]
    public let warnings: Int
    public let duplicates: Int
    public let corrections: Int

    public static func preview(source: TableSource, record: Int, pattern: TransformPattern) throws -> String? {
        guard record >= 2, record - 2 < source.rows.count else { throw DaymarkError("Choose a data record.") }
        return try TransformPlan(pattern, source: source).apply(source.rows[record - 2]).value
    }

    public init(source: TableSource, pattern: TransformPattern, corrections: [Int: String] = [:]) throws {
        let plan = try TransformPlan(pattern, source: source)
        guard corrections.allSatisfy({
            $0.key >= 2 && $0.key - 2 < source.rows.count && $0.value.utf8.count <= 32_768 &&
                !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { throw DaymarkError("Choose a valid record and a nonempty correction of at most 32 KB.") }

        var list = [Row]()
        var occurrences = [String: Int]()
        var bytes = 0
        var alerts = 0
        for (offset, row) in source.rows.enumerated() {
            if offset.isMultiple(of: 128) { try Task.checkCancellation() }
            let record = offset + 2
            let override = corrections[record]
            let generated = plan.apply(row)
            let value = override ?? generated.value
            let caution = Self.caution(value)
            if let value {
                bytes += value.utf8.count
                guard bytes <= 16 * 1024 * 1024 else { throw DaymarkError("The result exceeds 16 MB. Use a smaller selection of rows.") }
                occurrences[value, default: 0] += 1
            }
            if caution != nil { alerts += 1 }
            list.append(Row(record: record, value: value, missing: override == nil ? generated.missing : [],
                            caution: caution, corrected: override != nil, duplicate: false))
        }
        var repeated = 0
        for i in list.indices {
            if let value = list[i].value, occurrences[value, default: 0] > 1 {
                list[i].duplicate = true
                repeated += 1
            }
        }
        rows = list
        warnings = alerts
        duplicates = repeated
        self.corrections = corrections.count
    }

    /// The pasteboard carries one plain-text column. Avoid dangerous leading
    /// characters even behind whitespace, quotes and invisible format markers.
    /// JSON is the lossless alternative for multiline or formula-like values.
    public static func caution(_ value: String?) -> Caution? {
        guard let value else { return .missing }
        var first: Unicode.Scalar?
        for scalar in value.unicodeScalars {
            let category = scalar.properties.generalCategory
            if category == .control || category == .lineSeparator || category == .paragraphSeparator { return .split }
            if first == nil, !scalar.properties.isWhitespace, category != .format, scalar != "'", scalar != "\"" {
                first = scalar
            }
        }
        guard let first else { return .missing }
        return "=+-@＝＋－＠".unicodeScalars.contains(first) ? .formula : nil
    }

    public enum Format: Sendable { case clipboard, csv, json }
    public func encode(_ format: Format) throws -> Data {
        if format == .json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(rows)
        }

        guard warnings == 0 else {
            throw DaymarkError("Resolve the highlighted records before copying or saving a spreadsheet column. JSON keeps every record with its review status.")
        }
        let values = rows.compactMap(\.value)
        if format == .clipboard { return Data(values.joined(separator: "\n").utf8) }
        let cells = values.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return Data((["\"Result\""] + cells).joined(separator: "\r\n").utf8)
    }
}
