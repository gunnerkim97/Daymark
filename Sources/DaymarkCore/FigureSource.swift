import Foundation

/// A transient choice inside the editor. This is never encoded, indexed or
/// attached to a saved review. Only the user's selected text can be copied.
public struct FigureSource: Identifiable, Sendable {
    public enum ID: Hashable, Sendable {
        case section(UUID, UUID)
        case answer(UUID)
    }
    public let id: ID
    public let name: String
    public let body: String
    private let version: String
    private let limit: Int

    public init?(book: Manuscript, section: ManuscriptSection, exclusions: Set<MemorySourceKey>) {
        guard !exclusions.contains(MemorySourceKey(book)),
              !exclusions.contains(MemorySourceKey(kind: "manuscriptSection", id: section.id)),
              MemoryScreen.allowed(book.draft.title), MemoryScreen.allowed(section.title),
              MemoryScreen.allowed(section.body), section.body.contains(where: { !$0.isWhitespace }) else { return nil }
        id = .section(book.id, section.id)
        name = book.draft.title + " / " + section.title
        body = section.body
        version = book.revision.uuidString
        limit = FigurePassage.maxLength
    }

    public init?(answer: AgentRun, task: WorkItem, exclusions: Set<MemorySourceKey>) {
        guard AnswerComparison.isCandidate(answer), answer.taskID == task.id,
              !answer.reviewedMemoryRun, answer.memoryReceiptID == nil, answer.diaryAssist != true,
              answer.maskedDraft != true, answer.noteIDs.isEmpty, answer.parentRunID == nil,
              !exclusions.contains(MemorySourceKey(answer)), !exclusions.contains(MemorySourceKey(task)),
              MemoryScreen.allowed(task.tags), MemoryScreen.allowed(answer.title),
              MemoryScreen.allowed(answer.agent), MemoryScreen.allowed(answer.output) else { return nil }
        id = .answer(answer.id)
        name = answer.title + " / " + answer.agent
        body = answer.output
        version = task.id.uuidString + "/" + String(answer.sequence)
        limit = AnswerComparison.passageLimit
    }

    public func preview(_ span: NSRange) throws -> String {
        guard span.location >= 0, span.location <= body.utf16.count,
              span.length > 0, span.length <= body.utf16.count - span.location,
              let range = Range(span, in: body) else {
            throw DaymarkError("Select a complete passage.")
        }
        let text = String(body[range])
        guard text.contains(where: { !$0.isWhitespace }), text.utf8.count <= 40_000,
              span.length <= FigurePassage.maxLength, text.count <= limit else {
            throw DaymarkError("Select text within \(limit.formatted()) characters and 40,000 bytes.")
        }
        return text
    }

    fileprivate func matches(_ saved: Self) -> Bool {
        id == saved.id && version == saved.version &&
        name.utf8.elementsEqual(saved.name.utf8) && body.utf8.elementsEqual(saved.body.utf8)
    }
}

extension FigureService {
    /// Re-read the source, policy and switches together at the moment of
    /// copying. Subsequent edits belong to the independent comparison.
    public func excerpt(_ source: FigureSource, selection: NSRange) throws -> String {
        try database.memoryRead {
            let disabled = try database.all(FigureSwitches.self, limit: 1).first?.disabled ?? []
            let exclusions = try MemoryPolicy.current(database).exclusions
            let unavailable = DaymarkError("This source changed or is unavailable. Choose the passage again.")
            guard !disabled.contains("figures") else { throw unavailable }
            let current: FigureSource?
            switch source.id {
            case .section(let manuscript, let sectionID):
                guard !disabled.contains("writing"),
                      let book = try database.get(Manuscript.self, id: manuscript),
                      let section = book.draft.section(sectionID) else { throw unavailable }
                current = FigureSource(book: book, section: section, exclusions: exclusions)
            case .answer(let id):
                guard !disabled.contains("agents"), !disabled.contains("tasks"),
                      let answer = try database.get(AgentRun.self, id: id), let taskID = answer.taskID,
                      let task = try database.get(WorkItem.self, id: taskID) else { throw unavailable }
                current = FigureSource(answer: answer, task: task, exclusions: exclusions)
            }
            guard let current, source.matches(current) else { throw unavailable }
            return try current.preview(selection)
        }
    }
}
