import Foundation

public struct ReadingQueueService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Change: Sendable {
        fileprivate let item: ReadingQueue.Item
        fileprivate let before: UUID?
        fileprivate let after: UUID?
    }

    public struct Review: Identifiable, Sendable {
        public static let limit = 100
        public let entries: [ReadingQueue.Entry]
        public let id = UUID()

        public init(_ entries: [ReadingQueue.Entry]) throws {
            guard (1...Self.limit).contains(entries.count), !entries.contains(where: \.isRead),
                  Set(entries.map(\.id)).count == entries.count else {
                throw DaymarkError("Choose 1 to 100 distinct unread items.")
            }
            self.entries = entries
        }
    }

    public struct GroupChange: Sendable {
        fileprivate let changes: [Change]
    }

    public struct Proposal: Equatable, Sendable {
        public let item: ReadingQueue.Item
        public let question: ResearchQuestion?
        public let title: String
        public let body: String
        public let origin: String
        public let tags: [String]
        public var address: String? { item.article.website?.absoluteString }
    }

    public struct Save: Sendable {
        public let source: Note
        fileprivate let questionBefore: ResearchQuestion?
        fileprivate let questionAfter: ResearchQuestion?
    }

    /// The digest is authoritative, even if its routine was later removed.
    /// Recheck the source at the moment of action. Never fetch the article.
    private func validate(_ items: [ReadingQueue.Item], digestID: UUID) throws {
        let problem = DaymarkError("The digest changed or was removed. Open the reading list again.")
        guard let digest = try database.get(Note.self, id: digestID),
              case let .reading(articles, repositories, _) = digest.displayDigest else { throw problem }
        let host = repositories ? nil : LibraryDocuments.website(digest.sourceURL)?.host
        for item in items {
            guard digest.id == item.digestID, articles.indices.contains(item.position), item.article == articles[item.position],
                  item.id == ReadingQueue.Item.identity(digest.id, position: item.position, article: item.article),
                  (item.provider == .githubStars) == repositories, item.digestTitle == digest.title,
                  digest.createdAt.timeIntervalSince1970.rounded(.down) == item.captured.timeIntervalSince1970.rounded(.down),
                  item.source == (item.article.source ?? host) else { throw problem }
        }
    }

    public func draft(for item: ReadingQueue.Item) throws -> WorkItem {
        try validate([item], digestID: item.digestID)
        return item.taskDraft
    }

    @discardableResult
    public func mark(_ entry: ReadingQueue.Entry, read: Bool) throws -> Change? {
        let after = read ? entry.token ?? UUID() : nil
        let change = Change(item: entry.item, before: entry.token, after: after)
        try apply([change], reverse: false)
        return entry.token == after ? nil : change
    }

    public func undo(_ change: Change) throws {
        try apply([change], reverse: true)
    }

    @discardableResult
    public func markRead(_ review: Review) throws -> GroupChange {
        let changes = review.entries.map { Change(item: $0.item, before: nil, after: UUID()) }
        try apply(changes, reverse: false)
        return GroupChange(changes: changes)
    }

    public func undo(_ group: GroupChange) throws {
        try apply(group.changes, reverse: true)
    }

    /// Update each affected digest once. A stale row cancels the entire
    /// transaction, including writes to earlier digests in the same review.
    private func apply(_ changes: [Change], reverse: Bool) throws {
        try database.transaction {
            for (id, group) in Dictionary(grouping: changes, by: \.item.digestID) {
                try validate(group.map(\.item), digestID: id)
                let original = try database.get(ReadingReceipt.self, id: id) ?? ReadingReceipt(id: id)
                var receipt = original
                for change in group {
                    let key = change.item.id.uuidString
                    guard receipt.read[key] == (reverse ? change.after : change.before) else {
                        throw DaymarkError("The read status changed elsewhere. Review the items again.")
                    }
                    receipt.read[key] = reverse ? change.before : change.after
                }
                guard receipt != original else { continue }
                if receipt.read.isEmpty { try database.delete(ReadingReceipt.self, id: receipt.id) }
                else { try database.save(receipt) }
            }
        }
    }

    /// This preview describes exactly what will go into Library. Feed text is
    /// escaped as literal prose, including double brackets used by the graph.
    public static func preview(_ item: ReadingQueue.Item, question: ResearchQuestion? = nil) throws -> Proposal {
        guard !item.isSaved else {
            throw DaymarkError("A matching note already exists. Open the Library match to review it.")
        }
        if let question, question.sourceIDs.count >= ResearchService.sourceLimit {
            throw DaymarkError("That research question already has \(ResearchService.sourceLimit) sources.")
        }
        let headline = item.provider == .feed ? "Feed excerpt" : "Repository description"
        let summary = item.article.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [summary.isEmpty ? "No description was supplied." : literal(summary)]
        if let source = item.source { lines.append("**From**  " + literal(source)) }
        if let language = item.article.language { lines.append("**Language**  " + literal(language)) }
        lines.append("**Digest**  " + literal(item.digestTitle))
        let tags = question == nil ? ["reading"] : ["reading", "research"]
        return Proposal(item: item, question: question, title: item.title, body: lines.joined(separator: "\n\n"),
                        origin: headline, tags: tags)
    }

    private static func literal(_ text: String) -> String {
        var result = ""
        for character in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") {
            if "\\*_[]\u{0060}<>#~".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    public func save(_ proposal: Proposal) throws -> Save {
        try database.transaction {
            let item = proposal.item
            try validate([item], digestID: item.digestID)
            let index = ReadingQueue.Matches(try database.all(Note.self))
            let key = RoutineFeeds.articleKey(item.article.website)
            let found = index.notes(itemID: item.id, digestID: item.digestID, key: key)
            guard found.isEmpty else { throw DaymarkError("This item is already in Library. Open its matching note.") }
            var note = Note(title: proposal.title, body: proposal.body)
            note.origin = proposal.origin
            note.sourceURL = proposal.address
            note.tags = proposal.tags
            note.links = [item.digestID]
            note.readingItemID = item.id
            try LibraryDocuments.save(note, replacing: nil, in: database)
            var updated: ResearchQuestion?
            if let question = proposal.question {
                try ResearchService(database: database).attach([note.id], to: question)
                updated = try database.get(ResearchQuestion.self, id: question.id)
            }
            guard let source = try database.get(Note.self, id: note.id) else {
                throw DaymarkError("The source could not be saved.")
            }
            return Save(source: source, questionBefore: proposal.question, questionAfter: updated)
        }
    }

    public func undo(_ saved: Save) throws {
        try database.transaction {
            let id = saved.source.id
            let conflict = DaymarkError("This source now has new edits or links. It is still in Library.")
            guard try database.get(Note.self, id: id) == saved.source else { throw conflict }
            if let original = saved.questionBefore, let updated = saved.questionAfter {
                guard try database.get(ResearchQuestion.self, id: updated.id) == updated else { throw conflict }
                try database.save(original)
            }
            let notes = try database.all(Note.self)
            guard !LibraryIndex(notes: notes).related(to: id, includeSuggestions: false).contains(where: {
                $0.kind == .backlink || $0.kind == .mentionedBy || $0.kind == .reciprocal
            }), try !database.all(ResearchQuestion.self).contains(where: {
                $0.sourceIDs.contains(id) || $0.synthesisID == id
            }), try !database.all(AgentRun.self).contains(where: { $0.noteIDs.contains(id) }) else { throw conflict }
            try database.delete(Note.self, id: id)
        }
    }
}
