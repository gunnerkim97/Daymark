import Foundation

/// Editable material is independent of saved versions and of permission to
/// share a single section. Only this record can travel in a portable archive.
public struct Manuscript: Record {
    public static let kind = "manuscript"
    public let id: UUID
    public let revision: UUID
    public let updatedAt: Date
    public let draft: ManuscriptDraft

    public init(id: UUID = UUID(), draft: ManuscriptDraft, now: Date = Date()) throws {
        try draft.validate()
        self.id = id
        self.revision = UUID()
        self.updatedAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        self.draft = draft
    }
}

public struct ManuscriptDraft: Codable, Equatable, Sendable {
    public static let sectionLimit = 120_000
    public static let byteLimit = 2_000_000

    public var title: String
    public var target: Int?
    public var sections: [ManuscriptSection]
    public var sources: [ManuscriptSource]

    public init(title: String, target: Int? = nil, sections: [ManuscriptSection], sources: [ManuscriptSource] = []) {
        self.title = title
        self.target = target
        self.sections = sections
        self.sources = sources
    }

    public func validate() throws {
        try Self.checkName(title)
        guard target.map({ (1...1_000_000).contains($0) }) ?? true else {
            throw DaymarkError("Choose a target of 1 to 1,000,000 words or leave it blank.")
        }
        guard (1...300).contains(sections.count), Set(sections.map(\.id)).count == sections.count else {
            throw DaymarkError("Keep 1 to 300 distinct sections in each manuscript.")
        }
        guard sources.count <= 500, Set(sources.map(\.key)).count == sources.count else {
            throw DaymarkError("Choose up to 500 distinct passage keys.")
        }
        for section in sections {
            try Self.checkName(section.title)
            try Self.checkBody(section.body)
        }
        guard sections.reduce(0, { $0 + $1.body.utf8.count }) <= Self.byteLimit else {
            throw DaymarkError("Keep manuscript text within 2 MB. Split longer work into volumes.")
        }
        for source in sources { try source.passage.validate() }
    }

    static func checkName(_ title: String) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 140,
              title.utf8.count <= 1200, title.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil else {
            throw DaymarkError("Use a single line of 1 to 140 characters for each name.")
        }
    }

    static func checkBody(_ body: String) throws {
        guard body.utf16.count <= sectionLimit, !body.contains("\0") else {
            throw DaymarkError("Keep each section within 120,000 UTF-16 units and remove null characters.")
        }
    }

    public var ready: Int { sections.lazy.filter(\.finished).count }
    public var words: Int { sections.reduce(0) { $0 + $1.words } }
    public var nextSection: ManuscriptSection? { sections.first { !$0.finished } }
    public func section(_ id: UUID) -> ManuscriptSection? { sections.first { $0.id == id } }

    public mutating func move(_ id: UUID, to destination: Int) throws {
        guard let index = sections.firstIndex(where: { $0.id == id }), sections.indices.contains(destination) else {
            throw DaymarkError("Choose an existing section and position.")
        }
        sections.insert(sections.remove(at: index), at: destination)
    }

    public mutating func change(_ id: UUID, edit: (inout ManuscriptSection) throws -> Void) throws {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { throw DaymarkError("Reopen this section.") }
        try edit(&sections[index])
    }
}

public struct ManuscriptSection: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var title: String
    public var body: String
    public var finished: Bool

    public init(id: UUID = UUID(), title: String, body: String = "", finished: Bool = false) {
        self.id = id
        self.title = title
        self.body = body
        self.finished = finished
    }

    /// Count a writer's own text, excluding generated references and quotations.
    public var words: Int {
        let prose = WritingMarker.pattern.stringByReplacingMatches(
            in: body, range: NSRange(body.startIndex..., in: body), withTemplate: " ")
        var count = 0
        prose.enumerateSubstrings(in: prose.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }
}

/// The key stays with the passage throughout reordering and explicit repair.
/// Unlike an ordinal, it never silently retargets after deleting a source.
public struct ManuscriptSource: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let passage: RehearsalPassage
    public var key: String { String(id.uuidString.prefix(8)) }
    public var citation: String { "⟦C:\(key)⟧" }
    public var quotation: String { "⟦Q:\(key)⟧" }
    public init(id: UUID = UUID(), passage: RehearsalPassage) {
        self.id = id
        self.passage = passage
    }
}

public struct ManuscriptVersion: Record {
    public static let kind = "manuscriptVersion"
    public let id: UUID
    public let snapshot: Manuscript
    public let label: String
    public let savedAt: Date

    init(_ snapshot: Manuscript, label: String, now: Date) throws {
        try ManuscriptDraft.checkName(label)
        id = UUID()
        self.snapshot = snapshot
        self.label = label
        savedAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
    }
}
