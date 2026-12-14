import Foundation

/// A receipt stores identities, sequences and one-way source keys only.
/// Resolve every display label from the current workspace with current access.
public struct WorkshopRun: Record {
    public static let kind = "workshopRun"
    public let id: UUID
    public let approvedAt: Date
    public let recipeID: UUID?
    public let entries: [Entry]

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID { taskID }
        public let taskID: UUID
        public let sourceID: UUID
        public let actionID: UUID?
        let fingerprint: String
        let lineFingerprint: String?
        let taskVersion: Int64
        let meetingVersion: Int64?
    }
}

extension WorkshopService {
    /// Require the exact reviewed selection. Never silently shrink or extend
    /// a batch if a conflict appears or disappears.
    @discardableResult
    public func apply(_ plan: WorkshopPlan, changes: WorkshopChanges = .init(), approving ids: Set<String>) throws -> WorkshopRun {
        let available = Set(plan.proposals.map(\.id))
        guard changes.excluded.isSubset(of: available), Set(changes.edits.keys).isSubset(of: available) else {
            throw DaymarkError("An edited action is no longer present. Rebuild the preview.")
        }
        for output in changes.edits.values { try output.destination.validate() }
        let chosen = plan.review(changes).selected
        guard !chosen.isEmpty, chosen.count <= WorkshopPlan.approvalLimit, ids == Set(chosen.map(\.id)) else {
            throw DaymarkError("Review the selection and approve 1 to \(WorkshopPlan.approvalLimit) tasks.")
        }
        return try database.transaction {
            let projects = try checkAccess()
            guard try stamp(projects) == plan.stamp else {
                throw DaymarkError("The workspace changed. Rebuild the preview and review your selection again.")
            }
            for (id, fingerprint) in plan.revisions {
                guard let note = try database.get(Note.self, id: id), try revision(note) == fingerprint else {
                    throw DaymarkError("A note changed. Rebuild the preview before creating tasks.")
                }
            }
            let saved = try database.get(WorkshopRecipe.self, id: plan.recipe.id)
            let created = Date()
            var tasks = [String: WorkItem]()
            var links = [UUID: [UUID: UUID]]()
            for row in chosen {
                let output = row.output
                let destination = output.destination
                try destination.validate()
                try requireActive(destination.projectID, allowed: projects)
                if let day = output.deadline {
                    let calendar = Calendar(identifier: .gregorian)
                    guard calendar.component(.era, from: day) == 1, (1...9999).contains(calendar.component(.year, from: day)) else {
                        throw DaymarkError("Choose a deadline between years 1 and 9999.")
                    }
                }
                var task = WorkItem(title: output.title.trimmingCharacters(in: .whitespacesAndNewlines))
                task.createdAt = created
                task.projectID = destination.projectID
                task.duration = destination.minutes
                task.priority = destination.priority
                task.deadline = output.deadline.map(Calendar.current.startOfDay(for:))
                task.tags = row.proposal.tags
                if !row.proposal.owner.isEmpty { task.notes = "Owner  " + row.proposal.owner }
                tasks[row.id] = task
                if let actionID = row.proposal.actionID {
                    links[row.proposal.source.id, default: [:]][actionID] = task.id
                }
            }
            for row in chosen.reversed() {
                guard let task = tasks[row.id] else { throw DaymarkError("Review these tasks again.") }
                try database.storeTask(task)
            }
            let versions = try linkMeetings(links, attaching: true, at: created)
            let entries = try chosen.map { row -> WorkshopRun.Entry in
                guard let task = tasks[row.id], let seq = try database.proposalSequence(WorkItem.self, id: task.id) else {
                    throw DaymarkError("Could not verify the new tasks.")
                }
                let sourceID = row.proposal.source.id
                let meetingVersion = versions[sourceID]
                return WorkshopRun.Entry(taskID: task.id, sourceID: sourceID, actionID: row.proposal.actionID,
                                         fingerprint: row.proposal.fingerprint, lineFingerprint: row.proposal.lineFingerprint,
                                         taskVersion: seq, meetingVersion: meetingVersion)
            }
            let run = WorkshopRun(id: UUID(), approvedAt: created, recipeID: saved == plan.recipe ? saved?.id : nil,
                                  entries: entries)
            try database.save(run)
            return run
        }
    }

    /// Undo is all-or-nothing. Even editing a task and then restoring its
    /// original value counts as newer work. Never restore a deleted note.
    public func undo(_ run: WorkshopRun) throws {
        try database.transaction {
            let projects = try checkAccess()
            try checkReceipt(run)
            guard let seq = try database.proposalSequence(WorkshopRun.self, id: run.id) else {
                throw DaymarkError("This batch is no longer available.")
            }
            let ids = Set(run.entries.map(\.taskID))
            do { try database.checkProposalLinks(to: ids, after: seq) }
            catch { throw DaymarkError("Couldn’t verify that these tasks have no new links. The entire batch was kept.") }
            var links = [UUID: [UUID: UUID]]()
            for entry in run.entries {
                guard try database.proposalSequence(WorkItem.self, id: entry.taskID) == entry.taskVersion,
                      let task = try database.get(WorkItem.self, id: entry.taskID),
                      projects || task.projectID == nil else {
                    throw DaymarkError("A task changed or became unavailable. The entire batch was kept.")
                }
                if let actionID = entry.actionID {
                    let id = entry.sourceID
                    guard let before = entry.meetingVersion, try database.proposalSequence(Note.self, id: id) == before else {
                        throw DaymarkError("A meeting changed. The entire batch was kept.")
                    }
                    links[id, default: [:]][actionID] = entry.taskID
                }
            }
            _ = try linkMeetings(links, attaching: false, at: Date())
            try Triage(database: database).ensureUnlinked(ids)
            for id in ids { try database.delete(WorkItem.self, id: id) }
            try database.delete(WorkshopRun.self, id: run.id)
        }
    }

    public func forget(_ run: WorkshopRun) throws {
        try database.transaction {
            _ = try checkAccess()
            try checkReceipt(run)
            try database.delete(WorkshopRun.self, id: run.id)
        }
    }

    /// Validate and rewrite each note once even when many actions share it.
    private func linkMeetings(_ links: [UUID: [UUID: UUID]], attaching: Bool, at time: Date) throws -> [UUID: Int64] {
        var versions = [UUID: Int64]()
        let changed = DaymarkError("A meeting action changed. No tasks were changed.")
        for (id, actions) in links {
            guard var note = try database.get(Note.self, id: id),
                  var meeting = note.displayMeeting else { throw changed }
            for (actionID, taskID) in actions {
                guard let index = meeting.actions.firstIndex(where: { $0.id == actionID }),
                      meeting.actions[index].taskID == (attaching ? nil : taskID) else { throw changed }
                meeting.actions[index].taskID = attaching ? taskID : nil
            }
            try meeting.validate()
            note.body = meeting.markdown
            note.meeting = meeting
            note.updatedAt = time
            try database.save(note)
            guard let seq = try database.proposalSequence(Note.self, id: id) else { throw changed }
            versions[id] = seq
        }
        return versions
    }

    private func checkReceipt(_ run: WorkshopRun) throws {
        _ = try Triage(database: database).checked(run)
    }
}
