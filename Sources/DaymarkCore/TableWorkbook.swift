import Foundation

public struct TableRevision: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let columns: [String]
    public let rows: Int
    public let digest: String
    public let bytes: Int
    public let separator: TableSource.Separator
    public let added: Date
    public init(_ source: TableSource, now: Date = Date()) {
        self.id = source.id
        columns = source.columns
        rows = source.rows.count
        digest = source.digest
        bytes = source.byteCount
        separator = source.separator
        added = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
    }
}

/// A finding cites a particular source revision and query. The underlying
/// data stays in a separate record. Merely loading the dashboard needs no CSV.
public struct TableFinding: Codable, Equatable, Identifiable, Sendable {
    public struct Mark: Codable, Equatable, Identifiable, Sendable {
        public let key: String
        public let value: String
        public let count: Int
        public var id: String { key }
    }
    public let id: UUID
    public let title: String
    public let sourceID: UUID
    public let query: TableQuery
    public let group: String?
    public let total: String
    public let count: Int
    public let excluded: Int
    public let filtered: Int
    public let marks: [Mark]
    public let noteID: UUID?
    public fileprivate(set) var shared: Bool

    public init(title: String, report: TableReport, group: String? = nil, noteID: UUID? = nil) throws {
        self.id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceID = report.sourceID
        self.query = report.query
        self.group = group
        self.noteID = noteID
        self.shared = false
        let selected = report.groups.first { $0.key == group }
        guard let amount = selected?.value ?? report.total, group == nil || selected != nil else {
            throw DaymarkError("Choose at least one contributing row before saving a finding.")
        }
        guard TableWorkbook.short(self.title), (group?.utf8.count ?? 0) <= 400,
              report.groups.prefix(4).allSatisfy({ $0.key.utf8.count <= 400 }) else {
            throw DaymarkError("Use a short finding name and group by a column with short labels.")
        }
        total = TableReport.string(amount)
        count = selected?.records.count ?? report.included.count
        excluded = report.excluded.count
        filtered = report.filtered.count
        let records = selected.map { [$0] } ?? Array(report.groups.prefix(4))
        marks = records.map { Mark(key: $0.key, value: $0.text, count: $0.records.count) }
    }

    /// The exact contributing record numbers in an immutable source, with
    /// consecutive ranges combined. This makes the note readable for large sets.
    public func citation(report: TableReport, source: TableRevision) throws -> String {
        guard report.query == query, report.sourceID == sourceID, source.id == sourceID else {
            throw DaymarkError("Use the matching revision and question.")
        }
        let rows = report.groups.first { $0.key == group }?.records ?? report.included
        guard rows.count == count else { throw DaymarkError("Check the matching rows.") }
        var statement = [query.title, "Result  \(total)"]
        if let group { statement.append("Selected group  \(group)") }
        if let filter = query.details { statement.append("Filter  \(filter)") }
        if query.statistic != .count || query.filter?.condition.numeric == true {
            statement.append("Decimal format  \(query.mark.title)")
        }
        statement.append("Contributing rows  \(count)")
        statement.append("Excluded across the question  \(excluded)")
        statement.append("Outside the filter  \(filtered)")
        statement.append("Source revision  \(sourceID.uuidString)")
        statement.append("SHA-256  \(source.digest)")
        statement.append("Record numbers (header is 1)  \(Self.ranges(rows))")
        return statement.joined(separator: "\n").replacingOccurrences(of: "[[", with: "［［")
    }

    static func ranges(_ values: [Int]) -> String {
        var parts = [String]()
        var i = 0
        while i < values.count {
            let start = values[i]
            while i + 1 < values.count && values[i+1] == values[i] + 1 { i += 1 }
            parts.append(values[i] == start ? String(start) : "\(start)–\(values[i])")
            i += 1
        }
        return parts.joined(separator: ", ")
    }
}

public struct TableWorkbook: Record {
    public static let kind = "tableWorkbook"
    public let id: UUID
    public let title: String
    public let original: TableRevision
    public private(set) var versions: [TableRevision]
    public private(set) var findings: [TableFinding]
    public var current: TableRevision { versions.last ?? original }
    public var all: [TableRevision] { [original] + versions }

    public init(title: String, source: TableSource) throws {
        id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.short(self.title) else { throw DaymarkError("Name the table in 140 characters or fewer.") }
        original = TableRevision(source)
        versions = []
        findings = []
    }
    fileprivate static func short(_ string: String) -> Bool {
        !string.isEmpty && string.count <= 140 && string.utf8.count <= 1200 && !string.contains(where: { $0.isNewline })
    }

    public func appending(_ source: TableSource) throws -> Self {
        guard all.count < 20 else { throw DaymarkError("This table has 20 versions. Create another table.") }
        guard !all.contains(where: { $0.id == source.id }), current.digest != source.digest || current.separator != source.separator else {
            throw DaymarkError("This table is identical to the latest version.")
        }
        guard Set(current.columns) == Set(source.columns) else {
            throw DaymarkError("The columns changed. Use the same header names in any order, or start a new table.")
        }
        var value = self
        value.versions.append(TableRevision(source))
        return value
    }

    public func adding(_ finding: TableFinding) throws -> Self {
        guard findings.count < 100, !findings.contains(where: { $0.id == finding.id }),
              let source = all.first(where: { $0.id == finding.sourceID }) else {
            throw DaymarkError("Choose a saved revision and up to 100 findings.")
        }
        try finding.query.validate(columns: source.columns)
        var value = self
        value.findings.insert(finding, at: 0)
        return value
    }

    public func sharing(_ id: UUID, allowed: Bool) throws -> Self {
        guard let position = findings.firstIndex(where: { $0.id == id }) else { throw DaymarkError("The finding is missing.") }
        var value = self
        value.findings[position].shared = allowed
        return value
    }

    public func removing(_ id: UUID) -> Self {
        var value = self
        value.findings.removeAll { $0.id == id }
        return value
    }
}
