import Foundation

public struct BriefPolicy: Equatable, Sendable {
    public let disabled: Set<String>
    public let exclusions: Set<MemorySourceKey>

    public init(disabled: Set<String> = [], exclusions: Set<MemorySourceKey> = []) {
        self.disabled = disabled
        self.exclusions = exclusions
    }

    public var enabled: Bool { !disabled.contains("briefReview") }
    public var canLink: Bool { enabled && !disabled.contains("writing") }
    public var canShare: Bool { enabled && !disabled.contains("agents") }

    public func permits(_ book: Manuscript, section: ManuscriptSection) -> Bool {
        canLink && !exclusions.contains(MemorySourceKey(book)) &&
        !exclusions.contains(MemorySourceKey(kind: "manuscriptSection", id: section.id)) &&
        MemoryScreen.allowed(book.draft.title) && MemoryScreen.allowed(section.title) && MemoryScreen.allowed(section.body)
    }

    public func resolve(_ brief: BriefReview, manuscript: Manuscript? = nil) -> BriefReading? {
        guard enabled else { return nil }
        switch brief.draft {
        case .written(let text):
            return BriefReading(brief, status: .written, text: text)
        case .section(let source):
            guard let book = manuscript, source.manuscript == book.id, let section = book.draft.section(source.section),
                  permits(book, section: section) else {
                return BriefReading(brief, status: .unavailable, text: nil)
            }
            guard source.revision == book.revision else {
                return BriefReading(brief, status: .changed, text: nil)
            }
            return BriefReading(brief, status: .linked(book.draft.title, section.title), text: section.body)
        }
    }
}

public struct BriefReading: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case written, linked(String, String), changed, unavailable
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let requirement: BriefRequirement
        public let passage: BriefPassage?
        public let check: BriefCheck?
        public let shared: Bool
        public var id: UUID { requirement.id }

        public var needsNote: Bool { shared || passage?.copied == true || passage?.repeated == true }
        public func matches(_ filter: BriefFilter) -> Bool {
            switch filter {
            case .all: true
            case .missing: passage == nil
            case .linked: passage != nil
            case .checked: check != nil
            case .awaiting: passage != nil && check == nil
            }
        }
    }

    public let review: BriefReview
    public let status: Status
    public let text: String?
    public let rows: [Row]
    public var id: UUID { review.id }
    public var counts: BriefCounts { Self.counts(rows) }

    public struct Group: Identifiable, Equatable, Sendable {
        public let name: String
        public let anchor: UUID
        public let counts: BriefCounts
        public let id: String
    }

    public func filtered(_ filter: BriefFilter, group: String? = nil) -> [Row] {
        rows.filter { row in
            row.matches(filter) && (group == nil || BriefText.fold(row.requirement.deliverable) == group)
        }
    }

    public func group(containing requirement: UUID) -> Group? {
        guard let row = row(requirement) else { return nil }
        let key = BriefText.fold(row.requirement.deliverable)
        return groups.first { $0.id == key }
    }

    public var groups: [Group] {
        var seen = Set<String>()
        let grouped = Dictionary(grouping: rows) { BriefText.fold($0.requirement.deliverable) }
        return rows.compactMap {
            let name = $0.requirement.deliverable
            let id = BriefText.fold(name)
            guard seen.insert(id).inserted, let members = grouped[id] else { return nil }
            return Group(name: name, anchor: $0.id, counts: Self.counts(members), id: id)
        }
    }

    static func counts(_ rows: [Row]) -> BriefCounts {
        let linked = rows.filter { $0.passage != nil }.count
        return BriefCounts(linked: linked, checked: rows.filter { $0.check != nil }.count, missing: rows.count - linked)
    }

    /// One definition of a live link for the page, widget and tool. The
    /// manuscript has already been resolved against the current policy.
    fileprivate init(_ review: BriefReview, status: Status, text: String?) {
        self.review = review
        self.status = status
        self.text = text
        let links = review.requirements.compactMap { item -> BriefPassage? in
            guard let text, let link = item.passage, link.draftRevision == review.draftRevision,
                  link.requirementRevision == item.revision, let quote = BriefText.quote(link.range, in: text),
                  BriefText.digest(quote) == link.digest else { return nil }
            return link
        }
        let active = Set(links.map(\.id))
        var shared = Set<UUID>()
        var farthest: BriefPassage?
        for link in links.sorted(by: { $0.range.location < $1.range.location }) {
            if let last = farthest, NSMaxRange(last.range) > link.range.location {
                shared.insert(last.id)
                shared.insert(link.id)
            }
            if NSMaxRange(link.range) > (farthest.map { NSMaxRange($0.range) } ?? 0) { farthest = link }
        }
        rows = review.requirements.map { item in
            let current = item.passage.flatMap { active.contains($0.id) ? $0 : nil }
            let proof = item.check.flatMap { current?.id == $0.passageID ? $0 : nil }
            let overlaps = current.map { shared.contains($0.id) } ?? false
            return Row(requirement: item, passage: current, check: proof, shared: overlaps)
        }
    }

    public func row(_ id: UUID) -> Row? { rows.first { $0.id == id } }

    public func quote(_ link: BriefPassage) -> String? {
        guard let text, link.draftRevision == review.draftRevision,
              let result = BriefText.quote(link.range, in: text), BriefText.digest(result) == link.digest else { return nil }
        return result
    }

    public func selection(_ range: NSRange, for id: UUID) throws -> Row {
        guard let item = review.row(id), let text else { throw briefReviewChanged }
        let passage = try BriefIndex(text).passage(range, item: item, draft: review.draftRevision)
        let overlapping = try overlaps(for: item, range: range)
        return Row(requirement: item, passage: passage, check: nil, shared: !overlapping.isEmpty)
    }

    func overlaps(for item: BriefRequirement, range: NSRange) throws -> [UUID] {
        var result = [UUID]()
        for row in rows where row.id != item.id {
            guard let link = row.passage, NSIntersectionRange(link.range, range).length > 0 else { continue }
            guard BriefText.fold(row.requirement.deliverable) == BriefText.fold(item.deliverable) else {
                throw DaymarkError("This text already belongs to another delivery. Select a separate passage for this one.")
            }
            result.append(row.id)
        }
        return result
    }
}

let briefReviewChanged = DaymarkError("This brief or its draft changed. Reopen it and review the current text.")
