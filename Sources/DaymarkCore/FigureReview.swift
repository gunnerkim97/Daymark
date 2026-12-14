import CryptoKit
import Foundation

/// Stable within one review revision. Each index identifies an occurrence,
/// not a numeric value. A missing side is always distinct from a zero.
public struct FigureAddress: Hashable, Codable, Sendable {
    public let original: Int?
    public let draft: Int?
    public init(original: Int?, draft: Int?) { self.original = original; self.draft = draft }
}

struct FigureDecision: Equatable, Sendable, Codable {
    let address: FigureAddress
    let confirmed: Bool
    let note: String
}

/// A review pins only deliberate mappings and decisions. All counts, raw
/// spans and arithmetic are recomputed from the two original strings.
public struct FigureReview: Record {
    public static let kind = "figureReview"
    public let id: UUID
    public let revision: UUID
    public let title: String
    public let original: String
    public let draft: String
    public let approvals: Set<FigureUnit>
    public let updated: Date

    let decisions: [FigureDecision]
    let textVersion: String

    init(id: UUID = UUID(), title: String, original: String, draft: String,
         approvals: Set<FigureUnit>, decisions: [FigureDecision], now: Date) {
        self.id = id
        self.revision = UUID()
        self.title = title
        self.original = original
        self.draft = draft
        self.updated = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        self.approvals = approvals
        self.decisions = decisions
        self.textVersion = Self.fingerprint(original, draft)
    }

    /// Swift's normal String equality can hide a change from composed to
    /// decomposed Unicode. Position-based decisions require the same bytes.
    static func fingerprint(_ source: String, _ target: String) -> String {
        var sha = SHA256()
        sha.update(data: Data("figures/1\u{0}".utf8))
        sha.update(data: Data(source.utf8))
        sha.update(data: Data([0]))
        sha.update(data: Data(target.utf8))
        return Data(sha.finalize()).base64EncodedString()
    }
}

public enum FigureResult: Equatable, Sendable {
    case manual, unitMismatch, approval(FigureUnit), missing
    case different(FigureUnit, shortBy: Bool, difference: UInt64)
    case same

    public var isDifferent: Bool {
        if case .different = self { return true }
        return false
    }
}

public enum FigureFilter: String, Sendable, CaseIterable {
    case all, pending, different, unmatched, manual, checked
}

public struct FigureRow: Identifiable, Sendable, Equatable {
    public let id: FigureAddress
    public let original: FigureOccurrence?
    public let draft: FigureOccurrence?
    /// Explicit means the writer chose the correspondence or marked a single
    /// occurrence as intentionally unmatched. Unset means suggested by order.
    public let explicit: Bool
    public let checked: Bool
    public let note: String
    public let result: FigureResult
    public let alternatives: [Int]
    public let repeated: Bool

    public var needsNote: Bool { result != .same }
    public var hasPair: Bool { original != nil && draft != nil }

    public func included(in filter: FigureFilter) -> Bool {
        switch filter {
        case .all: true
        case .pending: !checked
        case .different: !checked && result.isDifferent
        case .unmatched: !checked && !hasPair
        case .checked: checked
        case .manual: !checked && hasPair && result != .same && !result.isDifferent
        }
    }

    static func compare(_ lhs: FigureOccurrence?, _ rhs: FigureOccurrence?,
                        approvals: Set<FigureUnit>) -> FigureResult {
        guard let lhs, let rhs else { return .missing }
        guard let source = lhs.amount, let target = rhs.amount else { return .manual }
        guard source.unit == target.unit else { return .unitMismatch }
        if let unit = source.bridge(to: target), !approvals.contains(unit) { return .approval(unit) }
        guard source.value != target.value else { return .same }
        let short = target.value < source.value
        let delta = short ? source.value - target.value : target.value - source.value
        return .different(source.unit, shortBy: short, difference: delta)
    }
}

public struct FigureCounts: Equatable, Sendable {
    public let total: Int
    public let checked: Int
    public let different: Int
    public let unmatched: Int
    public let manual: Int
    public var pending: Int { total - checked }
    public var awaitingMatchCheck: Int { pending - different - unmatched - manual }

    init(_ rows: [FigureRow]) {
        total = rows.count
        checked = rows.filter { $0.included(in: .checked) }.count
        different = rows.filter { $0.included(in: .different) }.count
        unmatched = rows.filter { $0.included(in: .unmatched) }.count
        manual = rows.filter { $0.included(in: .manual) }.count
    }

    public subscript(_ filter: FigureFilter) -> Int {
        switch filter {
        case .all: total
        case .pending: pending
        case .different: different
        case .unmatched: unmatched
        case .manual: manual
        case .checked: checked
        }
    }
}

struct FigureSwitches: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// This private, opt-in workspace record has no agent, export or Memory
/// reader. A full local database backup still includes the saved passages.
public struct FigureService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    private func enabled() throws {
        guard try database.all(FigureSwitches.self, limit: 1).first?.disabled.contains("figures") != true else {
            throw DaymarkError("Enable Bilingual figures in Settings first.")
        }
    }

    private func check(_ base: FigureReview?, id: UUID) throws {
        let stored = try database.get(FigureReview.self, id: id)
        guard stored == base, stored?.id == base?.id,
              stored?.original.utf8.elementsEqual(base?.original.utf8 ?? "".utf8) != false,
              stored?.draft.utf8.elementsEqual(base?.draft.utf8 ?? "".utf8) != false else {
            throw DaymarkError("The saved review changed or was removed. Reopen it or save your edits as another review.")
        }
    }

    public func load(_ id: UUID) throws -> FigureComparison {
        let record = try database.memoryRead {
            try enabled()
            guard let record = try database.get(FigureReview.self, id: id) else {
                throw DaymarkError("This review is no longer here.")
            }
            return record
        }
        return try FigureComparison(record)
    }

    public func save(_ candidate: FigureComparison, replacing base: FigureReview?) throws {
        let record = candidate.review
        guard base?.id == nil || base?.id == record.id else {
            throw DaymarkError("Save this comparison as a new review.")
        }
        try database.transaction {
            try enabled()
            try check(base, id: record.id)
            try database.save(record)
        }
    }

    public func remove(_ snapshot: FigureReview) throws {
        try database.transaction {
            try enabled()
            try check(snapshot, id: snapshot.id)
            try database.delete(FigureReview.self, id: snapshot.id)
        }
    }
}
