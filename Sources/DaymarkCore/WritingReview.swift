import Foundation
import CryptoKit

/// One invitation for one section at one exact manuscript revision. A shared
/// record contains no original text. A submitted proposal closes the link.
public struct WritingReview: Record {
    public static let kind = "writingReview"
    public let id: UUID
    public let token: UUID
    public let sectionID: UUID
    public let revision: UUID
    public let fingerprint: Data
    public let expires: Date
    public fileprivate(set) var proposal: String?

    fileprivate init(_ manuscript: Manuscript, section: ManuscriptSection, now: Date) throws {
        self.id = manuscript.id
        self.token = UUID()
        self.sectionID = section.id
        self.revision = manuscript.revision
        self.fingerprint = Data(SHA256.hash(data: try Database.encoder().encode(section)))
        self.expires = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970) + 1800)
    }

    public func matches(_ manuscript: Manuscript) -> Bool {
        guard manuscript.id == id, manuscript.revision == revision,
              let section = manuscript.draft.section(sectionID),
              let data = try? Database.encoder().encode(section) else { return false }
        return fingerprint == Data(SHA256.hash(data: data))
    }
}

extension WritingService {
    private func requireTools() throws {
        let disabled = try disabled()
        guard !disabled.contains("writing"), !disabled.contains("agents") else {
            throw DaymarkError("Enable Writing room and Agents on the desktop for section review.")
        }
    }

    @discardableResult
    public func invite(_ manuscript: Manuscript, sectionID: UUID, now: Date = Date()) throws -> WritingReview {
        try database.transaction {
            try requireTools()
            try requireCurrent(manuscript)
            if let previous = try database.get(WritingReview.self, id: manuscript.id),
               previous.proposal != nil || previous.expires > now {
                throw DaymarkError("Close the existing invitation or proposal first.")
            }
            guard let section = manuscript.draft.section(sectionID),
                  !section.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DaymarkError("Write some text in the selected section first.")
            }
            let markers = WritingMarker.scan(section.body)
            guard WritingMarker.brokenRange(section.body, excluding: markers) == nil,
                  markers.allSatisfy({ marker in manuscript.draft.sources.contains { $0.key == marker.key } }) else {
                throw DaymarkError("Repair the markers in this section before sharing.")
            }
            let request = try WritingReview(manuscript, section: section, now: now)
            try database.save(request)
            return request
        }
    }

    private func requireReview(_ review: WritingReview) throws {
        guard let stored = try database.get(WritingReview.self, id: review.id),
              try Database.encoder().encode(stored) == Database.encoder().encode(review) else {
            throw DaymarkError("The invitation changed. Check the latest review.")
        }
    }

    public func close(_ review: WritingReview) throws {
        try database.transaction {
            try requireReview(review)
            try database.delete(WritingReview.self, id: review.id)
        }
    }

    /// The tool surface never returns this internal record, the manuscript
    /// title, Library passages, section IDs, or an older version.
    public func invitations(now: Date = Date()) throws -> [(token: UUID, expires: Date)] {
        try database.transaction {
            try requireTools()
            return try database.all(WritingReview.self).compactMap { invitation in
                guard invitation.expires > now, invitation.proposal == nil,
                      let document = try database.get(Manuscript.self, id: invitation.id), invitation.matches(document) else { return nil }
                return (invitation.token, invitation.expires)
            }
        }
    }

    private func pending(_ token: UUID, now: Date) throws -> (WritingReview, ManuscriptSection) {
        try requireTools()
        guard let review = try database.all(WritingReview.self).first(where: { $0.token == token }),
              review.proposal == nil, review.expires > now,
              let manuscript = try database.get(Manuscript.self, id: review.id),
              review.matches(manuscript), let section = manuscript.draft.section(review.sectionID) else {
            throw DaymarkError("No active invitation for this token.")
        }
        return (review, section)
    }

    public func readSection(_ token: UUID, now: Date = Date()) throws -> (title: String, body: String) {
        try database.transaction {
            let section = try pending(token, now: now).1
            return (section.title, section.body)
        }
    }

    private func check(_ replacement: String, for section: ManuscriptSection) throws {
        try ManuscriptDraft.checkBody(replacement)
        guard !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !section.body.utf8.elementsEqual(replacement.utf8) else {
            throw DaymarkError("Propose a changed, nonempty section.")
        }
        let before = WritingMarker.scan(section.body), after = WritingMarker.scan(replacement)
        guard WritingMarker.brokenRange(replacement, excluding: after) == nil,
              before.elementsEqual(after, by: { $0.key == $1.key && $0.quotes == $1.quotes }) else {
            throw DaymarkError("Preserve every citation and quotation marker in its original order.")
        }
    }

    public func propose(_ replacement: String, token: UUID, now: Date = Date()) throws {
        try database.transaction {
            let (invitation, section) = try pending(token, now: now)
            try check(replacement, for: section)
            var submitted = invitation
            submitted.proposal = replacement
            try database.save(submitted)
        }
    }

    @discardableResult
    public func apply(_ review: WritingReview, replacing original: Manuscript, now: Date = Date()) throws -> Manuscript {
        try database.transaction {
            try requireTools()
            try requireCurrent(original)
            try requireReview(review)
            guard review.matches(original), let section = original.draft.section(review.sectionID),
                  let replacement = review.proposal else {
                throw DaymarkError("The manuscript changed. Read the proposal and request a new review.")
            }
            try check(replacement, for: section)
            var draft = original.draft
            try draft.change(section.id) {
                $0.body = replacement
                $0.finished = false
            }
            let result = try save(draft, replacing: original, savingBefore: "Before section rewrite", now: now)
            try database.delete(WritingReview.self, id: original.id)
            return result
        }
    }
}
