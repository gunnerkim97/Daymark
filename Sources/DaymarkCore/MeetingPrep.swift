import Foundation

/// Only live UUID references are stored. Supporting notes, including specific
/// decision versions, use the meeting's ordinary note links.
public struct MeetingPrepLinks: Codable, Equatable, Sendable {
    public internal(set) var projectID: UUID?
    public internal(set) var taskIDs: [UUID]

    func validate() throws {
        guard taskIDs.count <= MeetingPrep.limit, Set(taskIDs).count == taskIDs.count else {
            throw DaymarkError("Choose up to \(MeetingPrep.limit) different tasks for the agenda.")
        }
    }
}

/// The person supplies the question and duration. No event, calendar,
/// participant or account information is accepted by the planner.
public struct MeetingPrep: Equatable, Sendable {
    public static let limit = 8
    public static let duration = 10...180
    public var question: String
    public var minutes: Int
    public var projectID: UUID?
    public var taskIDs: [UUID]
    public var noteIDs: [UUID]

    public init(question: String = "", minutes: Int = 30, projectID: UUID? = nil,
                taskIDs: [UUID] = [], noteIDs: [UUID] = []) {
        self.question = question
        self.minutes = minutes
        self.projectID = projectID
        self.taskIDs = taskIDs
        self.noteIDs = noteIDs
    }

    /// Suggest only direct matches. Sharing a title or tag, or being linked
    /// by another note, never makes something part of the agenda.
    public func suggestedReading(notes: [Note], tasks: [WorkItem]) -> [Note] {
        guard projectID != nil || !taskIDs.isEmpty else { return [] }
        let selected = Set(taskIDs)
        var members = Set<UUID>()
        if let projectID {
            for task in tasks where task.projectID == projectID { members.insert(task.id) }
        }
        var exact = [Note](), project = [Note]()
        for note in notes {
            if Task.isCancelled { return [] }
            let ids = note.relatedTaskIDs
            if ids.contains(where: selected.contains) { exact.append(note) }
            else if let projectID, note.meeting?.preparation?.projectID == projectID || ids.contains(where: members.contains) {
                project.append(note)
            }
        }
        return exact + project
    }

    func validated() throws -> Self {
        var value = self
        value.question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(value.question.count), value.question.utf8.count <= 8192,
              !value.question.contains("\0"), !value.question.contains(where: \.isNewline) else {
            throw DaymarkError("Write the main question on one line, up to 500 characters.")
        }
        guard Self.duration.contains(minutes) else {
            throw DaymarkError("Choose a meeting length between 10 and 180 minutes.")
        }
        try MeetingPrepLinks(projectID: projectID, taskIDs: taskIDs).validate()
        guard noteIDs.count <= Self.limit, Set(noteIDs).count == noteIDs.count else {
            throw DaymarkError("Choose up to \(Self.limit) different notes and decisions in total.")
        }
        return value
    }
}

/// Local snapshots for review and optimistic checks. Never serialize the
/// snapshots or use the records themselves as CLI output.
#if !os(iOS)
public struct MeetingPrepPlan: Equatable, Sendable {
    public struct Slot: Equatable, Encodable, Sendable, Identifiable {
        public enum Kind: String, Encodable, Sendable { case background, work, question, wrap }
        public var id: Kind { kind }
        public let kind: Kind
        public let minutes: Int
        public let prompt: String
    }

    public let input: MeetingPrep
    public let project: Project?
    public let tasks: [WorkItem]
    public let notes: [Note]

    /// Reserve a short closing step. Each optional context group uses one
    /// block, leaving at least half the session for the main question.
    public var slots: [Slot] {
        let minutes = input.minutes
        let brief = max(1, minutes / 6)
        var result = [Slot]()
        if !notes.isEmpty {
            let prompt = notes.contains(where: { $0.decision != nil })
                ? "Which earlier decisions still hold?" : "What does the background reading tell us?"
            result.append(Slot(kind: .background, minutes: brief, prompt: prompt))
        }
        if !tasks.isEmpty {
            result.append(Slot(kind: .work, minutes: brief, prompt: "Which open tasks need help?"))
        }
        result.append(Slot(kind: .question, minutes: minutes - (result.count + 1) * brief, prompt: input.question))
        result.append(Slot(kind: .wrap, minutes: brief, prompt: "What did we decide? Who will do what by when?"))
        return result
    }

    public var agenda: String {
        slots.map { "**\($0.minutes) min**  \($0.prompt)" }.joined(separator: "\n\n")
    }

    /// This changes only the in-memory draft. Later edits remain possible.
    public func inserting(into previous: MeetingDraft) throws -> MeetingDraft {
        guard previous.meeting.agenda.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              previous.meeting.preparation == nil else {
            throw DaymarkError("Keep the existing agenda or clear it and its task and project links first.")
        }
        guard !input.noteIDs.contains(previous.id) else { throw DaymarkError("Choose another note to read.") }
        var draft = previous
        draft.meeting.agenda = agenda
        draft.meeting.preparation = MeetingPrepLinks(projectID: input.projectID, taskIDs: input.taskIDs)
        // Keep chosen readings visible even if the meeting already had many links.
        draft.links = input.noteIDs + previous.links.filter { !input.noteIDs.contains($0) }
        draft.prepReview = self
        return draft
    }

    /// Compare only retained links. Removing a stale link must remain possible,
    /// and reopening an old note must still work after a source disappears.
    func check(in draft: MeetingDraft, database: Database) throws {
        let links = draft.meeting.preparation
        func changed(_ title: String) -> DaymarkError {
            DaymarkError("An agenda source changed. Remove “\(title.prefix(60))” in Links before saving.")
        }
        if let project, links?.projectID == project.id,
           try database.get(Project.self, id: project.id) != project { throw changed(project.name) }
        for task in tasks where links?.taskIDs.contains(task.id) == true {
            guard try database.get(WorkItem.self, id: task.id) == task else { throw changed(task.title) }
        }
        var history: DecisionIndex?
        for note in notes where draft.links.contains(note.id) {
            guard try database.get(Note.self, id: note.id) == note else { throw changed(note.title) }
            if note.decision != nil {
                if history == nil { history = DecisionIndex(notes: try database.all(Note.self)) }
                guard history?.state(of: note) == .current else { throw changed(note.title) }
            }
        }
    }
}

public extension MeetingService {
    /// Read only explicitly selected records. A decision also needs the local
    /// revision history to reject ambiguous or retired versions.
    func prepareAgenda(_ request: MeetingPrep) throws -> MeetingPrepPlan {
        let input = try request.validated()
        return try database.transaction {
            let project = try input.projectID.map { id in
                guard let project = try database.get(Project.self, id: id), !project.archived else {
                    throw DaymarkError("Choose an active project or leave the meeting unassigned.")
                }
                return project
            }
            let tasks = try input.taskIDs.map { id in
                guard let task = try database.get(WorkItem.self, id: id), !task.isDone,
                      project == nil || task.projectID == project?.id else {
                    throw DaymarkError("Choose open tasks in the selected project.")
                }
                return task
            }
            let notes = try input.noteIDs.map { id in
                guard let note = try database.get(Note.self, id: id) else {
                    throw DaymarkError("A reading was removed. Review the selected notes.")
                }
                return note
            }
            if notes.contains(where: { $0.decision != nil }) {
                let index = DecisionIndex(notes: try database.all(Note.self))
                for note in notes where note.decision != nil && index.state(of: note) != .current {
                    throw DaymarkError("A selected decision is no longer current. Review the latest version.")
                }
            }
            return MeetingPrepPlan(input: input, project: project, tasks: tasks, notes: notes)
        }
    }
}

#endif
