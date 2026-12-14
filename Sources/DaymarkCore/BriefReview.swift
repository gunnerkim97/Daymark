import Foundation

/// The requirement, selected range and personal check have separate identities.
/// Keeping all three in one revision also makes reorder and relink atomic.
public struct BriefRequirement: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public internal(set) var revision: UUID
    public internal(set) var text: String
    public internal(set) var deliverable: String
    public internal(set) var passage: BriefPassage?
    public internal(set) var check: BriefCheck?
    public internal(set) var question: String?
    public internal(set) var change: Change?

    public enum Change: String, Sendable, Codable {
        case added, edited, changedDraft, ambiguous, newSource, relinked, shared, reopened
    }

    public init(text: String, deliverable: String = "") {
        id = UUID()
        revision = UUID()
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deliverable = deliverable.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var key: String { BriefText.fold(deliverable) + "\n" + BriefText.fold(text) }

    func validate() throws {
        try BriefText.line(text, max: 500, label: "requirement")
        if !deliverable.isEmpty { try BriefText.line(deliverable, max: 100, label: "deliverable") }
        if let question { try BriefText.question(question) }
    }

    public var suggestedQuestion: String {
        let subject = deliverable.isEmpty ? text : "\(deliverable) – \(text)"
        if BriefScan.matches(BriefScan.hangul, text) {
            return "“\(subject)”에 필요한 자료와 확인할 수 있는 곳을 알려 주시겠어요?"
        }
        return "Could you confirm what to include for “\(subject)” and where I can find it?"
    }
}

public struct BriefPassage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let requirementRevision: UUID
    public let draftRevision: UUID
    public let range: NSRange
    public let digest: String
    public let line: Int
    public let lastLine: Int
    public let repeated: Bool
    public let copied: Bool

    public var location: String {
        line == lastLine ? "Line \(line)" : "Lines \(line)–\(lastLine)"
    }
}

public struct BriefCheck: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let passageID: UUID
    public let checkedAt: Date
    public let note: String
}

/// A Writing room link never contains a draft, a quote, or a source title.
/// A moved, unavailable or withdrawn section can therefore be hidden in full.
public struct BriefSource: Codable, Equatable, Sendable {
    public let manuscript: UUID
    public let section: UUID
    public let revision: UUID
    public init(_ book: Manuscript, section: UUID) {
        self.manuscript = book.id
        self.section = section
        revision = book.revision
    }
}

public enum BriefDraft: Codable, Equatable, Sendable {
    case written(String)
    case section(BriefSource)

    public var localText: String? {
        if case .written(let text) = self { return text }
        return nil
    }

    public var source: BriefSource? {
        if case .section(let link) = self { return link }
        return nil
    }
}

public struct BriefReview: Record {
    public static let kind = "briefReview"
    public static let limit = 240
    public let id: UUID
    public internal(set) var revision: UUID
    public internal(set) var title: String
    public internal(set) var draft: BriefDraft
    public internal(set) var draftRevision: UUID
    public internal(set) var draftNumber: Int
    public internal(set) var requirements: [BriefRequirement]
    public internal(set) var updatedAt: Date

    public init(title: String, draft: BriefDraft, requirements: [BriefRequirement], now: Date = Date()) throws {
        id = UUID()
        revision = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.draft = draft
        self.requirements = requirements
        draftRevision = UUID()
        draftNumber = 1
        updatedAt = BriefText.second(now)
        guard requirements.allSatisfy({ $0.passage == nil && $0.check == nil }) else {
            throw DaymarkError("New requirements must start without linked passages or checks.")
        }
        try validate()
    }

    public func row(_ id: UUID) -> BriefRequirement? { requirements.first { $0.id == id } }

    /// Paste one requirement per line. Named deliveries expand before any
    /// totals are calculated, so one completed caption can only count once.
    public static func expand(_ lines: String, deliverables: String = "") throws -> [BriefRequirement] {
        guard lines.utf8.count <= 600_000, deliverables.utf8.count <= 240_000 else {
            throw DaymarkError("Shorten the list and try again.")
        }
        func split(_ value: String) -> [String] {
            value.split(whereSeparator: \.isNewline).map {
                $0.trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
        }
        let names = split(deliverables)
        let rows = split(lines).map { text -> String in
            let raw = text as NSString
            let prefix = BriefText.prefix.firstMatch(in: text, range: NSRange(location: 0, length: raw.length))
            return prefix.map { raw.substring(from: NSMaxRange($0.range)) } ?? text
        }
        guard rows.count * max(1, names.count) <= limit else {
            throw DaymarkError("Keep the expanded list within \(limit) requirements.")
        }
        let items = (names.isEmpty ? [""] : names).flatMap { name in
            rows.map { BriefRequirement(text: $0, deliverable: name) }
        }
        try validateList(items)
        return items
    }

    static func validateList(_ items: [BriefRequirement]) throws {
        guard (1...limit).contains(items.count), Set(items.map(\.id)).count == items.count else {
            throw DaymarkError("Keep 1 to \(limit) requirements in each brief.")
        }
        var keys = Set<String>()
        for row in items {
            try row.validate()
            guard keys.insert(row.key).inserted else {
                throw DaymarkError("A requirement is repeated. Give each delivery a different name or remove the duplicate.")
            }
        }
    }

    func validate() throws {
        try BriefText.line(title, max: 140, label: "brief title")
        if let text = draft.localText { try BriefText.body(text) }
        try Self.validateList(requirements)
        var ids = Set<UUID>()
        for item in requirements {
            if let passage = item.passage {
                guard passage.draftRevision == draftRevision, passage.requirementRevision == item.revision,
                      ids.insert(passage.id).inserted, passage.line > 0, passage.lastLine >= passage.line,
                      passage.range.location >= 0, passage.range.location < ManuscriptDraft.sectionLimit,
                      (1...BriefText.passageLimit).contains(passage.range.length) else {
                    throw DaymarkError("Review the links in this brief.")
                }
            }
            if let check = item.check {
                guard item.passage?.id == check.passageID, ids.insert(check.id).inserted else {
                    throw DaymarkError("Review the checks in this brief.")
                }
                if !check.note.isEmpty { try BriefText.question(check.note) }
            }
        }
    }
}

/// Only an explicit checkpoint retains earlier local text. Versions cannot
/// contain material from a linked manuscript, requirements or approvals.
public struct BriefVersion: Record {
    public static let kind = "briefVersion"
    public let id: UUID
    public let brief: UUID
    public let number: Int
    public let title: String
    public let text: String
    public let savedAt: Date
}

public struct BriefCounts: Equatable, Codable, Sendable {
    public let linked: Int
    public let checked: Int
    public let missing: Int
    public var total: Int { linked + missing }
    public var awaiting: Int { linked - checked }

    public init(linked: Int, checked: Int, missing: Int) {
        self.linked = linked
        self.checked = checked
        self.missing = missing
    }

    public static func sum(_ counts: [Self]) -> Self {
        counts.reduce(Self(linked: 0, checked: 0, missing: 0)) { first, second in
            Self(linked: first.linked + second.linked, checked: first.checked + second.checked,
                 missing: first.missing + second.missing)
        }
    }

    public subscript(filter: BriefFilter) -> Int {
        switch filter {
        case .all: total
        case .checked: checked
        case .linked: linked
        case .missing: missing
        case .awaiting: awaiting
        }
    }
}

public enum BriefFilter: String, CaseIterable, Sendable {
    case all, missing, linked, checked, awaiting
}
