import Foundation

/// Compare local wall-clock blocks including meetings that cross midnight.
/// A suggestion can warn about overlaps, but never reads external calendars.
struct ProposalSlot: Equatable, Sendable {
    let id: UUID
    let start: Int
    let end: Int
    init?(id: UUID, day: Date?, minute: Int?, duration: Int) {
        guard let day, let minute, let ordinal = Calendar(identifier: .gregorian).ordinality(of: .day, in: .era, for: day),
              (0..<1440).contains(minute), (1...1440).contains(duration) else { return nil }
        self.id = id
        self.start = ordinal * 1440 + minute
        self.end = start + duration
    }
    init?(_ row: ChangeProposal.Row) {
        guard let task = row.after else { return nil }
        self.init(id: row.recordID, day: task.day, minute: task.minute, duration: task.duration)
    }
    func overlaps(_ other: Self) -> Bool {
        other.id != id && other.start < end && other.end > start
    }
}

extension ProposalReview {
    func overlaps(for selected: Set<String>) -> [String: [ProposalSlot]] {
        let included = proposal.rows.filter { selected.contains($0.key) && $0.after != nil }
        let ids = Set(included.map(\.recordID))
        let agenda = slots.filter { !ids.contains($0.id) } + included.compactMap(ProposalSlot.init)
        var result = [String: [ProposalSlot]]()
        for row in included {
            guard let slot = ProposalSlot(row) else { continue }
            let others = agenda.filter(slot.overlaps)
            if !others.isEmpty { result[row.key] = others }
        }
        return result
    }

    public func warnings(for selected: Set<String>) -> [String: [String]] {
        let occupied = overlaps(for: selected)
        var result = [String: [String]]()
        for row in proposal.rows where selected.contains(row.key) {
            guard let task = row.after else { continue }
            var messages = [String]()
            if let list = occupied[row.key] {
                messages.append(list.count == 1 ? "Overlaps another Daymark task." : "Overlaps \(list.count) Daymark tasks.")
            }
            if let day = task.day, let deadline = task.deadline, day > deadline {
                messages.append("Scheduled after the deadline.")
            }
            if let minute = task.minute, minute + task.duration > 1440 {
                messages.append("Continues into the next day.")
            }
            if let prior = row.before, let reminder = prior.reminder, task.minute != nil,
               prior.minute != task.minute || prior.day != task.day {
                messages.append("The existing \(reminder)-minute reminder will move with the start.")
            }
            if task.minute != nil && task.waitsFor.contains(where: { id in
                !row.references.contains(where: { $0.id == id && $0.done })
            }) {
                messages.append("A prerequisite is still open.")
            }
            if !messages.isEmpty { result[row.key] = messages }
        }
        return result
    }
}

extension ProposalService {
    private func current(_ row: ChangeProposal.Row) throws -> Int64? {
        switch row.operation {
        case .createProject: return try database.proposalSequence(Project.self, id: row.recordID)
        case .createTask, .editTask: return try database.proposalSequence(WorkItem.self, id: row.recordID)
        case .appendNote: return try database.proposalSequence(Note.self, id: row.recordID)
        }
    }

    private func conflict(_ row: ChangeProposal.Row, projectNames: Set<String>) throws -> String? {
        let seq = try current(row)
        if seq != row.priorSequence {
            return seq == nil ? "The original was removed." : "The original changed after submission."
        }
        if row.operation == .createProject, projectNames.contains(Self.nameKey(row.title)) {
            return "A project with this name already exists."
        }
        for ref in row.references {
            let latest: Int64?
            switch ref.kind {
            case .project: latest = try database.proposalSequence(Project.self, id: ref.id)
            case .task: latest = try database.proposalSequence(WorkItem.self, id: ref.id)
            }
            if latest != ref.sequence {
                let type = ref.kind == .project ? "project" : "prerequisite"
                return latest == nil ? "A linked \(type) was removed." : "A linked \(type) changed after submission."
            }
        }
        return nil
    }

    public func review(_ id: UUID, taskSnapshot: [WorkItem]? = nil) throws -> ProposalReview {
        guard let proposal = try database.get(ChangeProposal.self, id: id),
              let seq = try database.proposalSequence(ChangeProposal.self, id: id) else {
            throw DaymarkError("The proposal was removed.")
        }
        var conflicts = [String: String]()
        var slots = [ProposalSlot]()
        var planned = [Date: Int]()
        if proposal.state == .pending {
            let names: Set<String> = proposal.rows.contains(where: { $0.operation == .createProject })
                ? Set(try database.all(Project.self).map { Self.nameKey($0.name) }) : []
            for row in proposal.rows {
                conflicts[row.key] = try conflict(row, projectNames: names)
            }
            let targets = proposal.rows.compactMap(ProposalSlot.init)
            let affected = ProposalDayImpact.days(for: proposal.rows)
            if !targets.isEmpty || !affected.isEmpty {
                let tasks = try taskSnapshot ?? database.all(WorkItem.self)
                for task in tasks {
                    if !task.isDone, let day = task.day, affected.contains(day) {
                        planned[day, default: 0] += min(1440, max(0, task.duration))
                    }
                    guard !targets.isEmpty, task.minute != nil, let slot = ProposalSlot(id: task.id, day: task.day, minute: task.minute, duration: task.duration),
                          targets.contains(where: { slot.overlaps($0) }) else { continue }
                    slots.append(slot)
                }
                slots.sort { $0.id.uuidString < $1.id.uuidString }
            }
        }
        return ProposalReview(proposal: proposal, conflicts: conflicts, slots: slots,
                              plannedMinutes: planned, sequence: seq)
    }

    private func check(_ review: ProposalReview) throws {
        guard let latest = try database.get(ChangeProposal.self, id: review.proposal.id), latest == review.proposal,
              try database.proposalSequence(ChangeProposal.self, id: latest.id) == review.sequence else {
            throw DaymarkError("This proposal changed. Reopen it to see the current decision.")
        }
    }

    /// This operation intentionally has no CLI or MCP entry point.
    @discardableResult
    public func apply(_ reviewed: ProposalReview, selected: Set<String>, now: Date = Date()) throws -> ChangeProposal {
        guard reviewed.proposal.state == .pending, !selected.isEmpty, selected.isSubset(of: reviewed.allKeys) else {
            throw DaymarkError("Choose changes in a pending proposal.")
        }
        guard reviewed.issues(for: selected).isEmpty else {
            throw DaymarkError("Resolve the selected conflicts and include all required changes first.")
        }
        return try database.transaction {
            try check(reviewed)
            let latest = try review(reviewed.proposal.id)
            guard latest.issues(for: selected).isEmpty,
                  latest.overlaps(for: selected) == reviewed.overlaps(for: selected),
                  latest.impact(for: selected) == reviewed.impact(for: selected) else {
                throw DaymarkError("A selected record, link or schedule changed. Review the proposal again.")
            }
            var result = latest.proposal
            for row in result.rows where selected.contains(row.key) {
                switch row.operation {
                case .createProject:
                    var project = Project(name: row.title)
                    project.id = row.recordID
                    project.createdAt = now
                    try database.save(project)
                case .createTask, .editTask:
                    var task: WorkItem
                    if row.operation == .createTask {
                        task = WorkItem(title: row.title)
                        task.id = row.recordID
                        task.createdAt = now
                    } else {
                        guard let old = try database.get(WorkItem.self, id: row.recordID),
                              row.before == ChangeProposal.TaskState(old), !old.isDone else {
                            throw DaymarkError("The original task is no longer available for editing.")
                        }
                        task = old
                    }
                    guard let state = row.after else { throw DaymarkError("Missing proposed task details.") }
                    if let project = state.projectID { try Triage(database: database).requireProject(project) }
                    try database.storeTask(state.updating(task))
                case .appendNote:
                    guard var note = try database.get(Note.self, id: row.recordID),
                          let added = row.note, try Self.version(note) == added.version else {
                        throw DaymarkError("The original note changed.")
                    }
                    note.body.append(added.suffix)
                    note.updatedAt = now
                    try database.save(note)
                }
                guard let sequence = try current(row) else { throw DaymarkError("The change could not be saved.") }
                result.applied.append(ChangeProposal.Applied(key: row.key, sequence: sequence))
            }
            result.decidedAt = now
            result.state = .applied
            try database.save(result)
            return try review(result.id).proposal
        }
    }

    public func decline(_ reviewed: ProposalReview, now: Date = Date()) throws {
        try database.transaction {
            try check(reviewed)
            var result = reviewed.proposal
            guard result.state == .pending else { throw DaymarkError("This proposal already has a decision.") }
            result.state = .declined
            result.decidedAt = now
            try database.save(result)
        }
    }

    public func remove(_ reviewed: ProposalReview) throws {
        try database.transaction {
            try check(reviewed)
            guard reviewed.proposal.state != .pending else {
                throw DaymarkError("Decline or apply this proposal first.")
            }
            try database.delete(ChangeProposal.self, id: reviewed.proposal.id)
        }
    }

    public func undo(_ reviewed: ProposalReview, now: Date = Date()) throws {
        try database.transaction {
            try check(reviewed)
            var result = reviewed.proposal
            guard result.state == .applied, let last = result.applied.map(\.sequence).max() else {
                throw DaymarkError("This proposal has no applied changes to undo.")
            }
            let selected = result.rows.filter { result.selected.contains($0.key) }
            let created = Set(selected.filter(\.isCreation).map(\.recordID))
            // Check the whole group before restoring a single field.
            for row in selected {
                guard let expected = result.applied.first(where: { $0.key == row.key }),
                      try current(row) == expected.sequence else {
                    throw DaymarkError("“\(row.title)” changed after approval. No changes were undone.")
                }
                if let before = row.before {
                    if let original = before.projectID, original != row.after?.projectID {
                        try Triage(database: database).requireProject(original, allowArchived: true)
                    }
                    for id in before.waitsFor where try database.proposalSequence(WorkItem.self, id: id) == nil {
                        throw DaymarkError("An original prerequisite is missing. No changes were undone.")
                    }
                }
            }
            try database.checkProposalLinks(to: created, after: last)
            for row in selected.reversed() {
                switch row.operation {
                case .createProject: try database.delete(Project.self, id: row.recordID)
                case .createTask: try database.delete(WorkItem.self, id: row.recordID)
                case .editTask:
                    guard let task = try database.get(WorkItem.self, id: row.recordID), let before = row.before else {
                        throw DaymarkError("The original task cannot be restored.")
                    }
                    try database.storeTask(before.updating(task))
                case .appendNote:
                    guard var note = try database.get(Note.self, id: row.recordID), let append = row.note,
                          note.body.utf8.suffix(append.suffix.utf8.count).elementsEqual(append.suffix.utf8) else {
                        throw DaymarkError("The note content has changed.")
                    }
                    // A trailing CR in the source and the first appended LF
                    // can form one grapheme. Restore the original bytes.
                    note.body = String(decoding: note.body.utf8.dropLast(append.suffix.utf8.count), as: UTF8.self)
                    note.updatedAt = append.lastUpdate
                    guard try Self.version(note) == append.version else {
                        throw DaymarkError("The original note cannot be restored exactly.")
                    }
                    try database.save(note)
                }
            }
            result.state = .undone
            result.decidedAt = now
            try database.save(result)
        }
    }
}
