import Foundation

/// A source is a candidate for local review. Only the explicitly selected
/// text can cross the boundary to ReadingPack. Even the title stays local.
public struct PackSource: Identifiable, Equatable, Sendable {
    public enum Origin: Hashable, Codable, Sendable {
        case note(UUID), noteTitle(UUID), task(UUID), finding(UUID, UUID), reply(UUID)
    }
    public let id: Origin
    public let title: String
    public let body: String
    public let previousVersion: Bool
    public init(note: Note, titleOnly: Bool = false) {
        id = titleOnly ? .noteTitle(note.id) : .note(note.id)
        title = note.title
        body = titleOnly ? note.title : note.body
        previousVersion = false
    }
    public init(task: WorkItem) {
        id = .task(task.id)
        title = task.title
        body = task.title
        previousVersion = false
    }
    public init?(table: TableWorkbook, findingID: UUID) {
        guard let finding = table.findings.first(where: { $0.id == findingID }) else { return nil }
        id = .finding(table.id, finding.id)
        title = table.title
        body = finding.title + "\n" + finding.total
        previousVersion = finding.sourceID != table.current.id
    }
    public init(reply: AgentRun) {
        id = .reply(reply.id)
        title = reply.title
        body = reply.output
        previousVersion = false
    }

    public func pick(_ exact: String) throws -> PackClip {
        let clean = exact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= ReadingPack.maxPassageBytes,
              body.range(of: clean, options: .literal) != nil else {
            throw DaymarkError("Choose an exact passage of up to 12,000 UTF-8 bytes in this source.")
        }
        return PackClip(source: self, excerpt: clean)
    }

    fileprivate var digest: String { ReadingPack.fingerprint(Data(body.utf8)) }
}

public struct PackClip: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let origin: PackSource.Origin
    public let localTitle: String
    public let text: String
    private let digest: String

    fileprivate init(source: PackSource, excerpt: String) {
        id = UUID()
        origin = source.id
        localTitle = String(source.title.prefix(240))
        text = excerpt
        digest = source.digest
    }

    public enum Match: String, Sendable, Equatable {
        case same = "Matches"
        case retained = "Text still present"
        case removed = "Text changed"
        case missing = "Unavailable"
        case earlier = "Older table"
        case hidden = "Source off"
        public var needsReview: Bool { self == .removed || self == .missing || self == .earlier }
    }

    public func compare(_ current: PackSource?) -> Match {
        guard let current, current.id == origin else { return .missing }
        if current.previousVersion { return .earlier }
        if current.digest == digest { return .same }
        return current.body.range(of: text, options: .literal) == nil ? .removed : .retained
    }
}

/// Saving an edition freezes the reader's IDs and passages. A later version
/// gets a different receipt so an old answer's E1 can never silently shift.
public struct PackReceipt: Record {
    public static let kind = "readingPack"
    public let id: UUID
    public let title: String
    public let clips: [PackClip]
    public let createdAt: Date
    public private(set) var answer: String
    public init(title: String, clips: [PackClip], createdAt: Date = Date()) throws {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 500, !name.contains(where: \.isNewline) else {
            throw DaymarkError("Give this edition a short private name.")
        }
        _ = try ReadingPack(clips.map(\.text))
        guard Set(clips.map(\.id)).count == clips.count,
              Set(clips.map(\.text)).count == clips.count else {
            throw DaymarkError("That passage already appears in this pack.")
        }
        self.id = UUID()
        self.title = name
        self.clips = clips
        self.createdAt = Date(timeIntervalSince1970: floor(createdAt.timeIntervalSince1970))
        self.answer = ""
    }

    public func reader() throws -> ReadingPack { try ReadingPack(clips.map(\.text)) }

    public func replacingAnswer(_ text: String) throws -> Self {
        guard text.utf8.count <= 120_000 else { throw DaymarkError("Keep the answer under 120,000 UTF-8 bytes.") }
        var copy = self
        copy.answer = text
        return copy
    }

    public func update(in db: Database, answer: String?) throws {
        try db.transaction {
            guard try db.get(Self.self, id: id) == self else {
                throw DaymarkError("This reading pack changed. Reopen it before making another edit.")
            }
            if let answer { try db.save(replacingAnswer(answer)) }
            else { try db.delete(Self.self, id: id) }
        }
    }
}

public extension PackReceipt {
    struct Reference: Identifiable, Equatable, Sendable {
        public let id: String
        public let clip: PackClip?
        public let uses: Int
    }

    /// We check that a bracketed identifier resolves within this edition.
    /// No test of agreement between a claim and its evidence is implied.
    func references(in text: String) -> [Reference] {
        guard text.utf8.count <= 120_000,
              let re = try? NSRegularExpression(pattern: #"\[([Ee][0-9]+)\]"#) else { return [] }
        let available = Dictionary(uniqueKeysWithValues: clips.enumerated().map { ("E\($0.offset + 1)", $0.element) })
        var order: [String] = []
        var counts: [String: Int] = [:]
        re.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { hit, _, _ in
            guard let hit, let range = Range(hit.range(at: 1), in: text) else { return }
            let alias = String(text[range])
            if counts[alias] == nil { order.append(alias) }
            counts[alias, default: 0] += 1
        }
        return order.map { Reference(id: $0, clip: available[$0], uses: counts[$0] ?? 0) }
    }
}
