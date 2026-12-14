import Foundation

/// Only a person can request a check. Suggested ranges, moving text,
/// renaming a requirement and adding a delivery never create verification.
public enum BriefRevision: Sendable {
    case rename(String)
    case draft(BriefDraft)
    case add([BriefRequirement])
    case adopt(BriefRequirement, range: NSRange)
    case edit(UUID, text: String, deliverable: String)
    case remove(UUID)
    case move(UUID, to: Int)
    case link(UUID, range: NSRange)
    case unlink(UUID)
    case check(UUID, note: String)
    case reopen(UUID)
    case question(UUID, text: String)
}

extension BriefReading {
    /// Preview and commit share the same rules. The service repeats this
    /// against the current authorized revision inside a short transaction.
    public func applying(_ change: BriefRevision, now: Date = Date()) throws -> BriefReview {
        var next = review
        func index(_ id: UUID) throws -> Int {
            guard let i = next.requirements.firstIndex(where: { $0.id == id }) else { throw briefReviewChanged }
            return i
        }

        func link(_ item: BriefRequirement, range: NSRange) throws {
            guard let text else { throw briefReviewChanged }
            let i = try index(item.id)
            let passage = try BriefIndex(text).passage(range, item: item, draft: next.draftRevision)
            let shared = Set(try overlaps(for: item, range: range))
            for j in next.requirements.indices where shared.contains(next.requirements[j].id) {
                if next.requirements[j].check != nil {
                    next.requirements[j].check = nil
                    next.requirements[j].change = .shared
                }
            }
            next.requirements[i].passage = passage
            next.requirements[i].check = nil
            next.requirements[i].change = item.check == nil ? nil : .relinked
        }

        func add(_ items: [BriefRequirement]) throws {
            guard !items.isEmpty, items.count <= BriefReview.limit,
                  items.allSatisfy({ $0.passage == nil && $0.check == nil }) else {
                throw DaymarkError("Add new requirements before linking or checking them.")
            }
            for var item in items {
                item.change = .added
                next.requirements.append(item)
            }
            try BriefReview.validateList(next.requirements)
        }

        switch change {
        case .rename(let title):
            next.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        case .draft(let replacement):
            try next.replaceDraft(with: replacement)
        case .add(let items):
            try add(items)
        case .adopt(let item, let range):
            try add([item])
            try link(item, range: range)
        case .edit(let id, let text, let deliverable):
            let i = try index(id)
            let original = next.requirements[i]
            var item = original
            item.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            item.deliverable = deliverable.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !original.text.utf8.elementsEqual(item.text.utf8) ||
                  !original.deliverable.utf8.elementsEqual(item.deliverable.utf8) else {
                throw DaymarkError("Change a requirement or its delivery name before saving.")
            }
            item.revision = UUID()
            item.passage = nil
            item.check = nil
            item.change = .edited
            next.requirements[i] = item
        case .remove(let id):
            next.requirements.remove(at: try index(id))
        case .move(let id, let destination):
            let i = try index(id)
            guard next.requirements.indices.contains(destination), i != destination else {
                throw DaymarkError("Choose another position in this list.")
            }
            let item = next.requirements.remove(at: i)
            next.requirements.insert(item, at: destination)
        case .link(let id, let range):
            guard let item = review.row(id) else { throw briefReviewChanged }
            try link(item, range: range)
        case .unlink(let id):
            let i = try index(id)
            next.requirements[i].passage = nil
            next.requirements[i].check = nil
            next.requirements[i].change = .reopened
        case .check(let id, let note):
            let i = try index(id)
            guard let row = row(id), let passage = row.passage, row.check == nil else {
                throw DaymarkError("Open the current linked passage before checking this requirement.")
            }
            let reason = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if row.needsNote {
                guard !reason.isEmpty else {
                    throw DaymarkError("Explain why this wording satisfies the requirement before checking it.")
                }
            }
            next.requirements[i].check = BriefCheck(id: UUID(), passageID: passage.id,
                                                    checkedAt: BriefText.second(now), note: reason)
            next.requirements[i].change = nil
        case .reopen(let id):
            let i = try index(id)
            guard next.requirements[i].check != nil else { throw briefReviewChanged }
            next.requirements[i].check = nil
            next.requirements[i].change = .reopened
        case .question(let id, let text):
            let i = try index(id)
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            next.requirements[i].question = value.isEmpty ? nil : value
        }
        next.revision = UUID()
        next.updatedAt = BriefText.second(now)
        try next.validate()
        return next
    }
}

extension BriefReview {
    mutating func replaceDraft(with replacement: BriefDraft) throws {
        let newRevision = UUID()
        if case .written(let previous) = draft, case .written(let updated) = replacement {
            try BriefText.body(updated)
            guard !previous.utf8.elementsEqual(updated.utf8) else {
                throw DaymarkError("This text is already the current draft.")
            }
            let old = BriefIndex(previous), new = BriefIndex(updated)
            for i in requirements.indices {
                guard let passage = requirements[i].passage else { continue }
                let fresh = new.preserving(passage, previous: old, item: requirements[i], draft: newRevision)
                requirements[i].passage = fresh
                requirements[i].change = fresh == nil && passage.repeated ? .ambiguous : .changedDraft
                requirements[i].check = nil
            }
        } else {
            guard draft != replacement else { throw DaymarkError("This section is already current.") }
            for i in requirements.indices where requirements[i].passage != nil {
                requirements[i].change = .newSource
                requirements[i].passage = nil
                requirements[i].check = nil
            }
        }
        guard draftNumber > 0, draftNumber < Int.max else { throw briefReviewChanged }
        draftNumber += 1
        draftRevision = newRevision
        draft = replacement
    }
}
