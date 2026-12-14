import Foundation

public struct FigureComparison: Sendable {
    public let review: FigureReview
    public let original: FigurePassage
    public let draft: FigurePassage
    public let rows: [FigureRow]
    public let counts: FigureCounts

    public init(title: String, original: String, draft: String, now: Date = Date()) throws {
        let record = FigureReview(title: Self.title(title), original: original, draft: draft,
                                  approvals: [], decisions: [], now: now)
        try self.init(record)
    }

    public init(_ record: FigureReview) throws {
        let source = try FigurePassage(record.original)
        let candidate = try FigurePassage(record.draft)
        try self.init(record, source, candidate)
    }

    private struct Key: Hashable {
        let unit: FigureUnit
        let value: UInt64

        init?(_ item: FigureOccurrence) {
            guard let amount = item.amount else { return nil }
            unit = amount.unit
            value = amount.value
        }
    }

    private static func title(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private init(_ record: FigureReview, _ source: FigurePassage, _ candidate: FigurePassage) throws {
        guard !record.title.isEmpty, Self.title(record.title) == record.title, record.title.count <= 120,
              record.title.utf8.count <= 700, !record.title.contains(where: { $0.isNewline || $0 == "\0" }) else {
            throw DaymarkError("Give your comparison a single-line name of up to 120 characters.")
        }
        guard !source.items.isEmpty || !candidate.items.isEmpty else {
            throw DaymarkError("Enter at least one figure using digits. Words alone are outside this check.")
        }
        guard record.textVersion == FigureReview.fingerprint(source.text, candidate.text),
              record.decisions.count <= source.items.count + candidate.items.count,
              record.approvals.allSatisfy({ $0.translation != nil }) else { throw Self.outdated }

        var left = Set<Int>(), right = Set<Int>()
        var explicit = [FigureAddress: FigureDecision]()
        var addresses = [FigureAddress]()
        for link in record.decisions {
            let key = link.address
            guard key.original != nil || key.draft != nil else { throw Self.outdated }
            if let i = key.original {
                guard source.items.indices.contains(i), left.insert(i).inserted else { throw Self.outdated }
            }
            if let i = key.draft {
                guard candidate.items.indices.contains(i), right.insert(i).inserted else { throw Self.outdated }
            }
            explicit[key] = link
            addresses.append(key)
        }
        let a = source.items.indices.filter { !left.contains($0) }
        let b = candidate.items.indices.filter { !right.contains($0) }
        for i in 0..<max(a.count, b.count) {
            addresses.append(.init(original: i < a.count ? a[i] : nil, draft: i < b.count ? b[i] : nil))
        }
        addresses.sort {
            let lhs = $0.original ?? Int.max, rhs = $1.original ?? Int.max
            return lhs == rhs ? ($0.draft ?? Int.max) < ($1.draft ?? Int.max) : lhs < rhs
        }
        let draftIndex = Dictionary(grouping: candidate.items, by: Key.init)
        let sourceIndex = Dictionary(grouping: source.items, by: Key.init)
        var output = [FigureRow]()
        for pair in addresses {
            let lhs = pair.original.map { source.items[$0] }, rhs = pair.draft.map { candidate.items[$0] }
            let result = FigureRow.compare(lhs, rhs, approvals: record.approvals)
            let check = explicit[pair]
            let accepted = check?.confirmed == true
            let note = check?.note ?? ""
            guard note.utf8.count <= 2_400, note.count <= 500, !note.contains("\0"), Self.title(note) == note,
                  (accepted || note.isEmpty), (!accepted || result == .same || !note.isEmpty) else { throw Self.outdated }
            let leftKey = lhs.flatMap(Key.init), rightKey = rhs.flatMap(Key.init)
            let alternatives: [Int]
            if leftKey != nil {
                alternatives = (draftIndex[leftKey] ?? []).compactMap { item in
                    guard item.id != pair.draft,
                          FigureRow.compare(lhs, item, approvals: record.approvals) == .same else { return nil }
                    return item.id
                }
            } else { alternatives = [] }
            let repeated = (leftKey != nil && (sourceIndex[leftKey]?.count ?? 0) > 1) ||
                (rightKey != nil && (draftIndex[rightKey]?.count ?? 0) > 1)
            output.append(FigureRow(id: pair, original: lhs, draft: rhs, explicit: check != nil,
                                    checked: accepted, note: note, result: result,
                                    alternatives: alternatives, repeated: repeated))
        }
        self.review = record
        self.original = source
        self.draft = candidate
        self.rows = output
        self.counts = FigureCounts(output)
    }

    private static var outdated: DaymarkError {
        DaymarkError("This figure selection changed. Open the review again before continuing.")
    }

    public func row(_ address: FigureAddress) -> FigureRow? { rows.first { $0.id == address } }

    public func rows(in filter: FigureFilter) -> [FigureRow] { rows.filter { $0.included(in: filter) } }

    public var translationChoices: [FigureUnit] {
        let a = Set(original.items.compactMap { $0.amount?.unit })
        let b = Set(draft.items.compactMap { $0.amount?.unit })
        return FigureUnit.allCases.filter { unit in
            guard unit.translation != nil, a.contains(unit), b.contains(unit) else { return false }
            let first = Set(original.items.compactMap { $0.amount?.unit == unit ? $0.amount?.koreanCount : nil })
            let second = Set(draft.items.compactMap { $0.amount?.unit == unit ? $0.amount?.koreanCount : nil })
            return first.union(second).count > 1
        }
    }

    public func revise(title: String, original: String, draft: String, now: Date = Date()) throws -> Self {
        let a = try FigurePassage(original)
        let b = try FigurePassage(draft)
        let remappedA = self.original.preservedIndices(in: a)
        let remappedB = self.draft.preservedIndices(in: b)
        var retained = [FigureDecision]()
        for decision in review.decisions {
            let i = decision.address.original.flatMap { remappedA[$0] }
            let j = decision.address.draft.flatMap { remappedB[$0] }
            guard (decision.address.original == nil) == (i == nil),
                  (decision.address.draft == nil) == (j == nil) else { continue }
            // An unmatched quantity may have gained a counterpart.
            if i == nil && !self.original.text.utf8.elementsEqual(a.text.utf8) { continue }
            if j == nil && !self.draft.text.utf8.elementsEqual(b.text.utf8) { continue }
            retained.append(.init(address: .init(original: i, draft: j), confirmed: decision.confirmed, note: decision.note))
        }
        let record = FigureReview(id: review.id, title: Self.title(title), original: original, draft: draft,
                                  approvals: review.approvals, decisions: retained, now: now)
        return try Self(record, a, b)
    }

    public func copy(title: String, retainDecisions: Bool = false, now: Date = Date()) throws -> Self {
        let record = FigureReview(title: Self.title(title), original: original.text, draft: draft.text,
                                  approvals: review.approvals, decisions: retainDecisions ? review.decisions : [], now: now)
        return try Self(record, original, draft)
    }

    private func applying(_ decisions: [FigureDecision], approvals: Set<FigureUnit>? = nil, now: Date) throws -> Self {
        let record = FigureReview(id: review.id, title: review.title, original: original.text, draft: draft.text,
                                  approvals: approvals ?? review.approvals, decisions: decisions, now: now)
        return try Self(record, original, draft)
    }

    /// Explicit pairings never displace an earlier decision. Free either
    /// end before moving it. Unlinked suggestions can move as pairs change.
    public func pair(original i: Int, draft j: Int, now: Date = Date()) throws -> Self {
        guard self.original.items.indices.contains(i), self.draft.items.indices.contains(j) else { throw Self.outdated }
        var decisions = [FigureDecision]()
        for decision in review.decisions {
            let key = decision.address
            if key.original == i || key.draft == j {
                if decision.confirmed || (key.original != nil && key.draft != nil) {
                    throw DaymarkError("Reopen and separate the existing pair before linking that figure.")
                }
                continue
            }
            decisions.append(decision)
        }
        decisions.append(.init(address: .init(original: i, draft: j), confirmed: false, note: ""))
        return try applying(decisions, now: now)
    }

    public func separate(_ key: FigureAddress, now: Date = Date()) throws -> Self {
        guard let row = row(key), row.hasPair, !row.checked else { throw Self.outdated }
        var decisions = review.decisions.filter { $0.address != key }
        for single in [FigureAddress(original: key.original, draft: nil), FigureAddress(original: nil, draft: key.draft)] {
            decisions.append(.init(address: single, confirmed: false, note: ""))
        }
        return try applying(decisions, now: now)
    }

    public func release(_ key: FigureAddress, now: Date = Date()) throws -> Self {
        guard let value = row(key), value.explicit, !value.checked else { throw Self.outdated }
        return try applying(review.decisions.filter { $0.address != key }, now: now)
    }

    /// Verifying a proposal explicitly chooses the corresponding clauses.
    /// No manual action may change a numeric difference into equality.
    public func check(_ key: FigureAddress, note: String = "", now: Date = Date()) throws -> Self {
        guard let value = row(key), !value.checked else { throw Self.outdated }
        let detail = Self.title(note)
        guard !value.needsNote || !detail.isEmpty else {
            throw DaymarkError("Explain what you checked by hand or why this difference is intentional.")
        }
        guard detail.count <= 500, detail.utf8.count <= 2_400, !detail.contains("\0") else {
            throw DaymarkError("Keep the note under 500 characters and 2,400 bytes.")
        }
        var decisions = review.decisions.filter { $0.address != key }
        decisions.append(.init(address: key, confirmed: true, note: detail))
        return try applying(decisions, now: now)
    }

    public func reopen(_ key: FigureAddress, now: Date = Date()) throws -> Self {
        guard let value = row(key), value.checked else { throw Self.outdated }
        var decisions = review.decisions.filter { $0.address != key }
        decisions.append(.init(address: key, confirmed: false, note: ""))
        return try applying(decisions, now: now)
    }

    public func approve(_ unit: FigureUnit, enabled: Bool, now: Date = Date()) throws -> Self {
        guard unit.translation != nil, translationChoices.contains(unit) || review.approvals.contains(unit) else {
            throw DaymarkError("Choose a matching Korean and English count unit in this review.")
        }
        guard review.approvals.contains(unit) != enabled else { return self }
        var choices = review.approvals
        if enabled { choices.insert(unit) } else { choices.remove(unit) }
        let decisions = review.decisions.map { decision -> FigureDecision in
            guard let i = decision.address.original, let j = decision.address.draft,
                  let a = original.items[i].amount, let b = draft.items[j].amount, a.bridge(to: b) == unit else {
                return decision
            }
            return .init(address: decision.address, confirmed: false, note: "")
        }
        return try applying(decisions, approvals: choices, now: now)
    }
}
