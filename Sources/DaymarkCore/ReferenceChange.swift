import Foundation
import CryptoKit

public struct ReferenceChange: Sendable {
    public let source: Note
    public let entry: ReferenceAudit.Entry
    public let previous: Note?
    /// A nil choice deliberately restores title matching, which may leave
    /// an unresolved reference even if the old choice still exists.
    public let choice: UUID?
    public let next: Note?
    public let state: ReferenceAudit.State
    public let digest: String

    init(source: Note, entry: ReferenceAudit.Entry, previous: Note?, target: UUID?, next: Note?,
         state: ReferenceAudit.State, matching: [UUID]) throws {
        self.source = source
        self.entry = entry
        self.previous = previous
        self.choice = target
        self.next = next
        self.state = state
        struct Snapshot: Encodable {
            let source: String
            let title: String
            let choice: UUID?
            let previous: String?
            let next: String?
            let candidates: [String]
        }
        let snapshot = try Snapshot(source: RecallCitation.version(source), title: entry.id.name, choice: target,
                                    previous: previous.map(RecallCitation.version), next: next.map(RecallCitation.version),
                                    candidates: matching.map(\.uuidString).sorted())
        digest = SHA256.hash(data: try Database.encoder().encode(snapshot)).map { String(format: "%02x", $0) }.joined()
    }
}

public struct ReferenceService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Receipt: Sendable {
        public let saved: Note
        fileprivate let review: ReferenceChange
    }

    public func audit() throws -> ReferenceAudit {
        try ReferenceAudit(notes: database.all(Note.self))
    }

    /// Build the index before taking the writer lock. SQLite's version and
    /// our own write counter invalidate it if any writer slips in meanwhile.
    public func apply(source: UUID, title: String, target: UUID?, digest: String, now: Date = Date()) throws -> Receipt {
        let version = database.version
        let latest = try audit().preview(source: source, title: title, target: target)
        let issue = DaymarkError("This link or its destination changed. Review it again before saving.")
        guard latest.digest == digest else { throw issue }
        var result = latest.source
        var choices = result.referenceChoices ?? [:]
        choices[latest.entry.id.name] = latest.choice
        result.referenceChoices = choices.isEmpty ? nil : choices
        result.updatedAt = now
        return try database.transaction {
            guard version == database.version else { throw issue }
            try database.save(result)
            guard let saved = try database.get(Note.self, id: source) else { throw issue }
            return Receipt(saved: saved, review: latest)
        }
    }

    public func undo(_ receipt: Receipt) throws {
        let version = database.version
        let review = receipt.review
        let entries = try database.all(Note.self)
        let issue = DaymarkError("The note or destination changed. Review the current link before editing it.")
        let saved = receipt.saved
        guard let current = entries.first(where: { $0.id == saved.id }),
              try RecallCitation.version(current) == RecallCitation.version(saved) else { throw issue }
        // Reconstruct the exact former choice, including a deleted destination.
        // The title roster and the selected notes must still agree with review.
        let before = ReferenceAudit(notes: entries.map { $0.id == saved.id ? review.source : $0 })
        guard let prior = try? before.preview(source: saved.id, title: review.entry.text, target: review.choice),
              prior.digest == review.digest else { throw issue }
        try database.transaction {
            guard version == database.version else { throw issue }
            try database.save(review.source)
        }
    }
}
