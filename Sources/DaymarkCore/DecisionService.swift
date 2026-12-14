import Foundation

public struct DecisionDraft: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var topic: String
    public var title: String
    public var rationale: String
    public var retired = false
    @CivilDay public var reviewOn: Date?
    public var previousID: UUID?
    public var sources: [DecisionRecord.Source]
    public var taskID: UUID?

    public init(replacing previous: Note? = nil, evidence: [Note] = []) {
        topic = previous?.decision?.topic ?? ""
        previousID = previous?.id
        title = ""
        rationale = ""
        sources = evidence.map(DecisionRecord.Source.init)
        taskID = previous?.taskID
    }
}

public struct DecisionService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Preview: Equatable, Encodable, Sendable {
        public let draft: DecisionDraft
        public let number: Int
        public let prior: Note?
        public let sourceTitles: [String]
        public let taskTitle: String?
    }

    public struct Receipt: Sendable {
        public let note: Note
        fileprivate let before: Note?
        fileprivate let after: Note?
    }

    public func preview(_ value: DecisionDraft) throws -> Preview {
        try database.transaction { try prepare(value) }
    }

    private func prepare(_ value: DecisionDraft) throws -> Preview {
        guard try database.get(Note.self, id: value.id) == nil else {
            throw DaymarkError("This decision has already been recorded.")
        }
        var draft = value
        let trim = CharacterSet.whitespacesAndNewlines
        draft.topic = draft.topic.trimmingCharacters(in: trim)
        draft.title = draft.title.trimmingCharacters(in: trim)
        draft.rationale = draft.rationale.trimmingCharacters(in: trim)
        guard (1...160).contains(draft.topic.count), !draft.topic.contains(where: \.isNewline) else {
            throw DaymarkError("Name the topic in one line, up to 160 characters.")
        }
        guard (1...240).contains(draft.title.count), !draft.title.contains(where: \.isNewline) else {
            throw DaymarkError("Describe the decision in one line, up to 240 characters.")
        }
        guard (1...24_000).contains(draft.rationale.count) else {
            throw DaymarkError("Explain the reasoning in up to 24,000 characters.")
        }
        guard !draft.retired || draft.previousID != nil && draft.reviewOn == nil else {
            throw DaymarkError("Only a previous decision can be retired. Clear its review date first.")
        }
        var prior: Note?
        var number = 1
        if let previousID = draft.previousID {
            let index = DecisionIndex(notes: try database.all(Note.self))
            guard let existing = index.byID[previousID], let record = existing.decision,
                  record.topic == draft.topic, record.number < 1_000_000,
                  index.state(of: existing) == .current || index.state(of: existing) == .retired else {
                throw DaymarkError("This decision is no longer the latest version. Open the topic and review it again.")
            }
            prior = existing
            number = record.number + 1
        }
        guard draft.sources.count <= DecisionRecord.sourceLimit, Set(draft.sources.map(\.id)).count == draft.sources.count else {
            throw DaymarkError("Choose up to \(DecisionRecord.sourceLimit) different notes as evidence.")
        }
        let sourceTitles = try draft.sources.map { reference in
            guard let note = try database.get(Note.self, id: reference.id), note.id != prior?.id,
                  reference.matches(note) else {
                throw DaymarkError("A source changed, was removed or is the previous decision. Review your sources again.")
            }
            return note.title
        }
        var taskTitle: String?
        if let taskID = draft.taskID {
            guard let task = try database.get(WorkItem.self, id: taskID) else {
                throw DaymarkError("The task no longer exists. Choose another or remove the link.")
            }
            taskTitle = task.title
        }
        return Preview(draft: draft, number: number, prior: prior, sourceTitles: sourceTitles, taskTitle: taskTitle)
    }

    public func apply(_ preview: Preview, now: Date = Date()) throws -> Receipt {
        try database.transaction {
            guard try prepare(preview.draft) == preview else {
                throw DaymarkError("This decision or its sources changed. Review the new version before recording.")
            }
            let draft = preview.draft
            let series = preview.prior?.decision?.seriesID ?? draft.id
            var note = Note(title: draft.title, body: draft.rationale)
            note.id = draft.id
            note.origin = "Decision"
            note.createdAt = now
            note.updatedAt = now
            note.taskID = draft.taskID
            note.links = [draft.previousID].compactMap { $0 } + draft.sources.map(\.id)
            note.tags = ["decision"]
            note.decision = DecisionRecord(topic: draft.topic, seriesID: series, number: preview.number,
                                           previousID: draft.previousID, replacedBy: nil, retired: draft.retired,
                                           sources: draft.sources, reviewOn: CivilDay(wrappedValue: draft.reviewOn))
            guard note.decision?.valid(in: note) == true else {
                throw DaymarkError("This decision has invalid links. Check the sources and try again.")
            }
            var after: Note?
            if var original = preview.prior {
                original.decision?.replacedBy = note.id
                try database.save(original)
                after = original
            }
            try database.save(note)
            return Receipt(note: note, before: preview.prior, after: after)
        }
    }

    public func undo(_ receipt: Receipt) throws {
        try database.transaction {
            let id = receipt.note.id
            let checker = Triage(database: database)
            _ = try checker.checked(receipt.note)
            let notes = try database.all(Note.self)
            guard !notes.contains(where: { $0.links.contains(id) }),
                  try !database.all(ResearchQuestion.self).contains(where: { $0.sourceIDs.contains(id) }),
                  try !database.all(DecisionAudience.self).contains(where: { $0.id == id || $0.refers(to: id) }),
                  try !database.all(AgentRun.self).contains(where: { $0.noteIDs.contains(id) }) else {
                throw DaymarkError("The new decision is now linked to other work.")
            }
            if let after = receipt.after, let old = receipt.before {
                _ = try checker.checked(after)
                try database.save(old)
            }
            try database.delete(Note.self, id: id)
        }
    }
}
