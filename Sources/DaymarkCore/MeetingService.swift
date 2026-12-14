import Foundation

/// All rows are proposals. A saved meeting can contain uncreated action
/// items indefinitely. Nothing is added to Tasks until the user applies a plan.
public struct MeetingPlan: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: UUID { action.id }
        public let action: MeetingAction
        public let matches: Int
        public let repeated: Bool
        public let uniqueMatch: WorkItem?
        public var suggested: Bool { matches == 0 && !repeated }
    }

    public let draft: MeetingDraft
    public let project: Project?
    public let rows: [Row]
    fileprivate let matches: [String: [UUID]]
}

public struct MeetingService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Receipt: Sendable {
        public let note: Note
        public let tasks: [WorkItem]
        public let attached: Int
        fileprivate let unlinked: Note
    }

    /// Saving a meeting is independent of creating any follow-up tasks.
    @discardableResult
    public func save(_ draft: MeetingDraft) throws -> Note {
        try database.transaction {
            try check(draft)
            return try write(draft)
        }
    }

    /// Recover the user's text when an optimistic edit has lost its base.
    /// Stable task links stay intact. Copying the note never clones tasks.
    @discardableResult
    public func saveCopy(_ draft: MeetingDraft) throws -> Note {
        try database.transaction {
            guard draft.original?.displayMeeting != nil else {
                throw DaymarkError("Save the new meeting first.")
            }
            try checkLinks(draft)
            var copy = try draft.materialize()
            copy.id = UUID()
            copy.title = String(copy.title.prefix(8185)) + " (copy)"
            copy.createdAt = Date()
            if let taskID = copy.taskID, try database.get(WorkItem.self, id: taskID) == nil { copy.taskID = nil }
            try LibraryDocuments.save(copy, replacing: nil, in: database)
            return try read(copy.id)
        }
    }

    public func preview(_ draft: MeetingDraft, projectID: UUID? = nil) throws -> MeetingPlan {
        try check(draft)
        let project: Project?
        if let id = projectID {
            guard let value = try database.get(Project.self, id: id), !value.archived else {
                throw DaymarkError("Choose an active project or leave the tasks unassigned.")
            }
            project = value
        } else { project = nil }

        func key(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }

        let pending = draft.pending
        let keys = Set(pending.map { key($0.title) })
        let attached = Set(draft.meeting.actions.compactMap(\.taskID))
        var matches = [String: [UUID]]()
        var samples = [String: WorkItem]()
        if !keys.isEmpty {
            for task in try database.all(WorkItem.self) where !task.isDone {
                let title = key(task.title)
                guard keys.contains(title) else { continue }
                matches[title, default: []].append(task.id)
                if !attached.contains(task.id) { samples[title] = task }
            }
        }

        var seen = Set(draft.meeting.actions.filter { $0.taskID != nil }.map { key($0.title) })
        let rows = pending.map { action in
            let title = key(action.title)
            let count = matches[title]?.count ?? 0
            return MeetingPlan.Row(action: action, matches: count, repeated: !seen.insert(title).inserted,
                                   uniqueMatch: count == 1 ? samples[title] : nil)
        }
        return MeetingPlan(draft: draft, project: project, rows: rows, matches: matches)
    }

    /// New and existing refer to action IDs. An existing task can be attached
    /// only if its identity and current contents exactly match the review.
    @discardableResult
    public func apply(_ plan: MeetingPlan, creating new: Set<UUID>, attaching existing: Set<UUID> = []) throws -> Receipt {
        let ids = new.union(existing)
        guard !ids.isEmpty, ids.isSubset(of: Set(plan.rows.map(\.id))), new.isDisjoint(with: existing) else {
            throw DaymarkError("Select at least one action from the preview and use each action only once.")
        }
        return try database.transaction {
            let latest = try preview(plan.draft, projectID: plan.project?.id)
            guard latest == plan else {
                throw DaymarkError("A project or matching task changed. Review the tasks again.")
            }
            var draft = plan.draft
            let before = try draft.materialize()
            let byAction = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.id, $0) })
            var tasks = [WorkItem]()
            for index in draft.meeting.actions.indices {
                let action = draft.meeting.actions[index]
                if new.contains(action.id) {
                    var task = WorkItem(title: action.title.trimmingCharacters(in: .whitespacesAndNewlines))
                    task.projectID = plan.project?.id
                    task.deadline = action.deadline
                    task.tags = draft.tags
                    let owner = action.owner.trimmingCharacters(in: .whitespacesAndNewlines)
                    var lines = [String]()
                    if !owner.isEmpty { lines.append("Owner  " + owner) }
                    lines.append("Meeting  " + before.title)
                    lines.append(DaymarkLink.record(.note, before.id).address)
                    task.notes = lines.joined(separator: "\n")
                    tasks.append(task)
                    draft.meeting.actions[index].taskID = task.id
                } else if existing.contains(action.id) {
                    guard let task = byAction[action.id]?.uniqueMatch else {
                        throw DaymarkError("Choose an action with one available matching task.")
                    }
                    draft.meeting.actions[index].taskID = task.id
                }
            }
            // Validate the complete link set before writing the first task.
            try draft.meeting.validate()
            for task in tasks.reversed() { try database.storeTask(task) }
            let note = try write(draft)
            return Receipt(note: note, tasks: tasks, attached: existing.count, unlinked: before)
        }
    }

    /// Undo creates no new task or note. The original meeting edits stay
    /// saved, while any reused task remains exactly as the user left it.
    @discardableResult
    public func undo(_ receipt: Receipt) throws -> Note {
        try database.transaction {
            let guardrail = Triage(database: database)
            _ = try guardrail.checked(receipt.note)
            for task in receipt.tasks { try guardrail.checked(task) }
            try LibraryDocuments.save(receipt.unlinked, replacing: receipt.note, in: database)
            if !receipt.tasks.isEmpty {
                try guardrail.ensureUnlinked(Set(receipt.tasks.map(\.id)))
                for task in receipt.tasks { try database.delete(WorkItem.self, id: task.id) }
            }
            return try read(receipt.note.id)
        }
    }

    /// Repair missing links explicitly. Replacing or detaching a link never
    /// deletes, completes, recreates or otherwise edits either task.
    @discardableResult
    public func link(_ actionID: UUID, in note: Note, to task: WorkItem?) throws -> Note {
        try database.transaction {
            var draft = MeetingDraft(note: note)
            guard note.displayMeeting != nil,
                  let index = draft.meeting.actions.firstIndex(where: { $0.id == actionID }) else {
                throw DaymarkError("Reopen the meeting to review its actions.")
            }
            if let task { try Triage(database: database).checked(task) }
            draft.meeting.actions[index].taskID = task?.id
            return try write(draft)
        }
    }

    private func check(_ draft: MeetingDraft) throws {
        _ = try draft.materialize()
        try checkLinks(draft)
        if let original = draft.original {
            guard original.displayMeeting != nil else { throw DaymarkError("Open a saved meeting first.") }
            try Triage(database: database).checked(original)
        } else if try database.get(Note.self, id: draft.id) != nil {
            throw DaymarkError("This meeting is already saved. Reopen the note to continue.")
        }
    }

    private func checkLinks(_ draft: MeetingDraft) throws {
        if let links = draft.meeting.preparation {
            let prior = draft.original?.meeting?.preparation
            let review = draft.prepReview?.input
            let allowedProject = review?.projectID ?? prior?.projectID
            let allowedTasks = Set(review?.taskIDs ?? prior?.taskIDs ?? [])
            guard (links.projectID == nil || links.projectID == allowedProject),
                  Set(links.taskIDs).isSubset(of: allowedTasks) else {
                throw DaymarkError("Prepare an agenda to add new task and project links.")
            }
        }
        try draft.prepReview?.check(in: draft, database: database)
        let linked = draft.original?.displayMeeting?.actions.filter { $0.taskID != nil } ?? []
        guard linked == draft.meeting.actions.filter({ $0.taskID != nil }) else {
            throw DaymarkError("Manage linked actions from the saved meeting.")
        }
    }

    private func write(_ draft: MeetingDraft) throws -> Note {
        let note = try draft.materialize()
        let originalLinks = Set(draft.original?.links ?? [])
        for id in note.links where !originalLinks.contains(id) {
            guard try database.get(Note.self, id: id) != nil else {
                throw DaymarkError("A linked note was deleted. Remove the missing link to save.")
            }
        }
        try LibraryDocuments.save(note, replacing: draft.original, in: database)
        return try read(note.id)
    }

    private func read(_ id: UUID) throws -> Note {
        guard let note = try database.get(Note.self, id: id) else {
            throw DaymarkError("Could not read the saved meeting.")
        }
        return note
    }
}
