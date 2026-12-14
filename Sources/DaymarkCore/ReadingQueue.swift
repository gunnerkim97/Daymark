import Foundation
import CryptoKit

/// A digest-local bookmark. The key is the original note's UUID. No text, URL,
/// remote identifier or model input is copied to this local-only record.
public struct ReadingReceipt: Record {
    public static let kind = "readingReceipt"
    public let id: UUID
    var read: [String: UUID] = [:]
    init(id: UUID) { self.id = id }
}

/// A reading entry belongs to one particular digest. Two feeds can cover the
/// same address with different text. Preserve both reports and their origins
/// while detecting a shared destination before creating a Library source.
public struct ReadingQueue: Sendable {
    public enum Provider: String, CaseIterable, Codable, Sendable {
        case feed, githubStars

        public var title: String { self == .feed ? "RSS or Atom" : "GitHub stars" }
    }

    public enum Scope: String, CaseIterable, Sendable { case all, unread, read, saved }

    public struct Source: Identifiable, Encodable, Equatable, Sendable {
        public let id: UUID
        public let title: String
        public let fromItem: Bool
    }

    public struct Item: Identifiable, Encodable, Equatable, Sendable {
        public let id: UUID
        public let provider: Provider
        public let digestID: UUID
        public let digestTitle: String
        public let captured: Date
        public let routineID: UUID?
        public let routineTitle: String?
        public let position: Int
        public let article: NoteDigest.Article
        public let source: String?
        public let matchingNotes: [Source]
        public let otherReports: Int
        public var isSaved: Bool { !matchingNotes.isEmpty }
        public var title: String {
            let value = article.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
            return article.website?.host ?? "Untitled item"
        }

        /// Stays stable after a title edit to the parent note or after a backup
        /// restore. No two positions in the same digest can alias one another.
        static func identity(_ digest: UUID, position: Int, article: NoteDigest.Article) -> UUID {
            // Restoring a different digest with the same note ID must never
            // attribute its article to an unrelated saved source.
            var input = Data("daymark.reading.\(digest.uuidString).\(position)".utf8)
            for field in [article.title, article.detail, article.address, article.source, article.language] {
                input.append(0)
                if let field {
                    input.append(contentsOf: String(field.utf8.count).utf8)
                    input.append(0)
                    input.append(contentsOf: field.utf8)
                }
            }
            let bytes = Array(SHA256.hash(data: input).prefix(16))
            return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], (bytes[6] & 15) | 128,
                               bytes[7], (bytes[8] & 63) | 128, bytes[9], bytes[10], bytes[11], bytes[12],
                               bytes[13], bytes[14], bytes[15]))
        }

        fileprivate var searchKey: Data {
            let fields = [title, article.detail, source, article.language, article.website?.absoluteString, digestTitle, routineTitle]
            return ReadingQueue.searchKey(fields.compactMap { $0 }.joined(separator: "\u{0}"))
        }

        public var taskDraft: WorkItem {
            let verb = provider == .feed ? "Read " : "Review "
            var task = WorkItem(title: verb + title)
            let origin = DaymarkLink.record(.note, digestID).address
            let details = [article.website?.absoluteString, article.detail, digestTitle, origin].compactMap { value in
                value?.isEmpty == false ? value : nil
            }
            task.notes = details.joined(separator: "\n\n")
            task.tags = ["reading"]
            return task
        }
    }

    public struct Entry: Identifiable, Encodable, Equatable, Sendable {
        public let item: Item
        let token: UUID?
        public var id: UUID { item.id }
        public var isRead: Bool { token != nil }
    }

    public let items: [Item]
    private let lookup: [UUID: Int]
    private var marks: [UUID: ReadingReceipt]
    private let keys: [Data]

    /// Prepare normalized UTF-8 once on the background indexing path. A query
    /// can then compare bytes without folding each source and URL per keystroke.
    private static func searchKey(_ value: String) -> Data {
        let folded = value.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
        return Data(folded.utf8)
    }

    public init(notes: [Note], routines: [Routine] = [], runs: [RoutineRun] = [], receipts: [ReadingReceipt] = []) {
        let jobs = Dictionary(routines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var byNote = [UUID: UUID]()
        for run in runs {
            if let id = run.noteID, jobs[run.routineID] != nil { byNote[id] = run.routineID }
        }
        marks = Dictionary(receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let matches = Matches(notes)
        var rows = [(Note, Provider, [NoteDigest.Article], [String?])]()
        var counts = [String: Int]()
        for note in notes where note.digest != nil {
            guard case let .reading(articles, repositories, _) = note.displayDigest else { continue }
            let keys = articles.map { RoutineFeeds.articleKey($0.website) }
            for case let key? in keys { counts[key, default: 0] += 1 }
            rows.append((note, repositories ? .githubStars : .feed, articles, keys))
        }
        rows.sort {
            if $0.0.createdAt != $1.0.createdAt { return $0.0.createdAt > $1.0.createdAt }
            return $0.0.id.uuidString < $1.0.id.uuidString
        }
        var result = [Item]()
        var positions = [UUID: Int]()
        for (note, provider, articles, keys) in rows {
            let job = byNote[note.id].flatMap { jobs[$0] }
            let feedHost = LibraryDocuments.website(note.sourceURL)?.host
            for (position, article) in articles.enumerated() {
                let id = Item.identity(note.id, position: position, article: article)
                guard positions[id] == nil else { continue }
                positions[id] = result.count
                let source = article.source ?? (provider == .feed ? feedHost : nil)
                let key = keys[position]
                let already = matches.notes(itemID: id, digestID: note.id, key: key)
                result.append(Item(id: id, provider: provider, digestID: note.id, digestTitle: note.title,
                                   captured: note.createdAt, routineID: job?.id, routineTitle: job?.title,
                                   position: position, article: article, source: source,
                                   matchingNotes: already, otherReports: max(0, (key.flatMap { counts[$0] } ?? 1) - 1)))
            }
        }
        lookup = positions
        items = result
        keys = result.map(\.searchKey)
    }

    /// Index only ordinary source notes. A digest's URL is a feed address,
    /// not evidence that the user saved every article from that feed.
    struct Matches {
        private var byArticle = [UUID: [Source]]()
        private var byURL = [String: [Source]]()

        init(_ notes: [Note]) {
            for note in notes where note.digest == nil {
                if let item = note.readingItemID {
                    byArticle[item, default: []].append(Source(id: note.id, title: note.title, fromItem: true))
                }
                if let key = RoutineFeeds.articleKey(LibraryDocuments.website(note.sourceURL)) {
                    byURL[key, default: []].append(Source(id: note.id, title: note.title, fromItem: false))
                }
            }
        }

        func notes(itemID: UUID, digestID: UUID, key: String?) -> [Source] {
            var seen: Set<UUID> = [digestID]
            let linked = (byArticle[itemID] ?? []) + (key.flatMap { byURL[$0] } ?? [])
            return linked.filter { seen.insert($0.id).inserted }.sorted {
                if $0.fromItem != $1.fromItem { return $0.fromItem }
                return $0.id.uuidString < $1.id.uuidString
            }
        }
    }

    public mutating func update(_ receipts: [ReadingReceipt]) {
        marks = Dictionary(receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func entry(_ id: UUID) -> Entry? {
        lookup[id].map { entry(items[$0]) }
    }

    private func entry(_ item: Item) -> Entry {
        Entry(item: item, token: marks[item.digestID]?.read[item.id.uuidString])
    }

    public func filtered(_ scope: Scope = .all, provider: Provider? = nil, routine: UUID? = nil,
                         digest: UUID? = nil, query: String = "") -> [Entry] {
        let term = Self.searchKey(String(query.prefix(512)).trimmingCharacters(in: .whitespacesAndNewlines))
        var rows = [Entry]()
        if term.isEmpty { rows.reserveCapacity(items.count) }
        for (index, item) in items.enumerated() {
            guard provider == nil || provider == item.provider,
                  routine == nil || routine == item.routineID,
                  digest == nil || digest == item.digestID,
                  term.isEmpty || keys[index].range(of: term) != nil else { continue }
            let row = entry(item)
            switch scope {
            case .unread: if row.isRead { continue }
            case .read: if !row.isRead { continue }
            case .saved: if !item.isSaved { continue }
            case .all: break
            }
            rows.append(row)
        }
        return rows
    }

    public init(database: Database) throws {
        self.init(notes: try database.all(Note.self), routines: try database.all(Routine.self),
                  runs: try database.all(RoutineRun.self), receipts: try database.all(ReadingReceipt.self))
    }
}
