import Foundation

/// A closed vocabulary prevents personal model names from reaching the workspace.
public enum UsageImportFamily: String, Codable, CaseIterable, Sendable {
    case codex, opus, sonnet, haiku, otherClaude, neon, carbon, hydrogen, argon, otherGemini

    public var provider: AgentProvider {
        switch self {
        case .codex: return .codex
        case .opus, .sonnet, .haiku, .otherClaude: return .claude
        case .neon, .carbon, .hydrogen, .argon, .otherGemini: return .geminiCLI
        }
    }

    public var label: String {
        switch self {
        case .codex: return AgentProvider.codex.label
        case .otherClaude: return "Other Claude"
        case .otherGemini: return "Other Gemini"
        default: return rawValue.capitalized
        }
    }
}

/// Only day-level measurements are retained. No individual message has saved token counts.
public struct UsageImportCell: Codable, Equatable, Sendable {
    public let day: String
    public let family: UsageImportFamily
    public let input: Int
    public let output: Int
    public var total: Int { input + output }
}

public struct UsageImportRecord: Record {
    public static let kind = "usageImport"
    public let id: UUID
    public let provider: AgentProvider
    public let cells: [UsageImportCell]
    // Opaque, unordered keys prevent double counting copied messages across files.
    let messageKeys: Set<UUID>

    /// Only complete, growing session copies are eligible. Never reduce a saved count.
    func extends(_ old: Self) -> Bool {
        guard provider == old.provider, old.messageKeys.isSubset(of: messageKeys) else { return false }
        let current = Dictionary(grouping: cells, by: \.day)
        return old.cells.allSatisfy { previous in
            current[previous.day]?.contains {
                $0.family == previous.family && $0.input >= previous.input && $0.output >= previous.output
            } == true
        }
    }
}

public struct UsageImportSummary: Equatable, Sendable {
    public let input: Int
    public let output: Int
    public var total: Int { input + output }
    public let days: [String]
    public let byFamily: [UsageImportFamily: Int]
    public let byDay: [String: Int]

    /// UTC stays fixed across system time zone changes, even after the raw timestamps are discarded.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    public init(_ records: [UsageImportRecord], provider: AgentProvider? = nil, day: String? = nil,
                lastDays: Int? = nil, now: Date = Date()) {
        let today = AgentUsageReport.dayKey(now, calendar: Self.calendar)
        let start = lastDays.flatMap { Self.calendar.date(byAdding: .day, value: 1 - max(1, $0), to: now) }
            .map { AgentUsageReport.dayKey($0, calendar: Self.calendar) }
        var input = 0, output = 0
        var families = [UsageImportFamily: Int](), dates = [String: Int]()
        for record in records where provider == nil || provider == record.provider {
            for cell in record.cells {
                if let start, cell.day < start || cell.day > today { continue }
                if let day, day != cell.day { continue }
                input += cell.input
                output += cell.output
                families[cell.family, default: 0] += cell.total
                dates[cell.day, default: 0] += cell.total
            }
        }
        self.input = input
        self.output = output
        days = dates.keys.sorted(by: >)
        byFamily = families
        byDay = dates
    }
}

public enum UsageImportIssue: String, Error, Sendable, CaseIterable {
    case unavailable, tooLarge, unsupported, noUsage, invalid, fork, overlap, older, duplicate
}

/// A reviewed change holds aggregate-only snapshots. File access ends before the preview appears.
public struct UsageImportPlan: Identifiable, Sendable {
    public let id = UUID()
    public let fileCount: Int
    public let added: Int
    public let updated: Int
    public let skipped: [UsageImportIssue: Int]
    public let changes: [AgentProvider: Int]
    public var canApply: Bool { added + updated > 0 }
    private let before: [UUID: UsageImportRecord]
    private let after: [UUID: UsageImportRecord]

    /// Reads only explicitly chosen files. Run on a background task.
    public init(files: [URL], existing: [UsageImportRecord]) throws {
        guard (1...50).contains(files.count) else { throw DaymarkError("Choose 1 to 50 session files at a time.") }
        fileCount = files.count
        before = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var next = before
        var issues = [UsageImportIssue: Int]()
        var covered = Set<UUID>()
        for record in existing { covered.formUnion(record.messageKeys) }
        var remaining = 128 * 1024 * 1024
        for file in files {
            try Task.checkCancellation()
            do {
                let record = try UsageImportReader.read(file, remaining: &remaining)
                let previous = next[record.id]
                guard previous != record else { throw UsageImportIssue.duplicate }
                if let previous, !record.extends(previous) { throw UsageImportIssue.older }
                let fresh = record.messageKeys.subtracting(previous?.messageKeys ?? [])
                guard covered.isDisjoint(with: fresh) else { throw UsageImportIssue.overlap }
                if before[record.id] != previous { issues[.older, default: 0] += 1 }
                next[record.id] = record
                covered.formUnion(fresh)
            } catch let issue as UsageImportIssue {
                issues[issue, default: 0] += 1
            }
        }
        var deltas = [AgentProvider: Int](), added = 0, updated = 0
        var total = 0
        for record in next.values {
            let amount = record.cells.reduce(0) { $0 + $1.total }
            // Keep all future workspace totals well inside Int bounds.
            guard amount <= 1_000_000_000_000_000 - total else {
                throw DaymarkError("These session totals exceed Daymark’s import limit.")
            }
            total += amount
            let old = before[record.id]
            guard old != record else { continue }
            if old == nil { added += 1 } else { updated += 1 }
            deltas[record.provider, default: 0] += amount - (old?.cells.reduce(0) { $0 + $1.total } ?? 0)
        }
        after = next
        skipped = issues
        changes = deltas
        self.added = added
        self.updated = updated
    }

    public func apply(to db: Database) throws -> UsageImportUndo {
        guard canApply else { throw DaymarkError("No new usage to save.") }
        return try UsageImportUndo(expected: before, replacement: after).apply(to: db)
    }

    public static func clear(_ records: [UsageImportRecord], in db: Database) throws -> UsageImportUndo {
        try UsageImportUndo(expected: Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) }),
                            replacement: [:]).apply(to: db)
    }
}

public struct UsageImportUndo: Sendable {
    fileprivate let expected: [UUID: UsageImportRecord]
    fileprivate let replacement: [UUID: UsageImportRecord]

    @discardableResult
    public func apply(to db: Database) throws -> Self {
        try db.transaction {
            let current = try db.all(UsageImportRecord.self)
            guard current.count == expected.count, current.allSatisfy({ expected[$0.id] == $0 }) else {
                throw DaymarkError("Imported usage changed. Review the current totals before trying again.")
            }
            for record in expected.values where replacement[record.id] == nil {
                try db.delete(UsageImportRecord.self, id: record.id)
            }
            for record in replacement.values where expected[record.id] != record {
                try db.save(record)
            }
            return Self(expected: replacement, replacement: expected)
        }
    }
}
