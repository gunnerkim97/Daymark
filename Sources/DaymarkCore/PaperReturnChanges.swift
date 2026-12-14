import Foundation

extension PaperReturnService {
    /// The person chooses every row. No selection is inferred from a mark.
    /// A second explicit confirmation follows this preview of the repeats.
    public func plan(_ review: PaperReturnReview, scan: PaperScan, selected: Set<UUID>,
                     completed: Date, now: Date = Date()) throws -> PaperReturnPlan {
        try review.validate(scan)
        let rows = review.rows.filter { selected.contains($0.id) }
        guard !rows.isEmpty, rows.count == selected.count else {
            throw DaymarkError("Select at least one box from this page.")
        }
        let instant = try timestamp(completed, on: review.page, now: now)
        return try database.memoryRead {
            let latest = try current(review.page.id)
            guard latest.version == review.version, latest.page == review.page else { throw unavailable }
            var actions = [PaperReturnPlan.Action]()
            for row in rows {
                let mark = scan.boxes[row.index].mark
                guard mark != .blank, row.status == .ready, let task = row.task,
                      latest.rows[row.index].status == .ready, latest.rows[row.index].task == task else {
                    throw DaymarkError("Choose a marked or unclear box for an unchanged, open task.")
                }
                let next = try task.nextRepeat(ifCompletedAt: instant, calendar: calendar)
                actions.append(.init(row: row, next: next, mark: mark))
            }
            return PaperReturnPlan(page: review.page, actions: actions, completed: instant,
                                   version: review.version, timeZone: calendar.timeZone)
        }
    }

    private func timestamp(_ value: Date, on page: PaperChecklist, now: Date) throws -> Date {
        let seconds = value.timeIntervalSince1970
        guard seconds.isFinite, value <= now, floor(seconds / 60) >= floor(page.issued.timeIntervalSince1970 / 60) else {
            throw DaymarkError("Choose a completion time from when this page was prepared up to now.")
        }
        return Date(timeIntervalSince1970: floor(seconds))
    }

    @discardableResult
    public func apply(_ plan: PaperReturnPlan, approved: Bool = false,
                      now: Date = Date()) throws -> PaperChecklist.Batch {
        guard approved, !plan.actions.isEmpty, plan.timeZone == calendar.timeZone else {
            throw DaymarkError("Review and confirm each selected task and the completion time first.")
        }
        return try database.transaction {
            let latest = try current(plan.page.id)
            var page = latest.page
            guard page == plan.page, latest.version == plan.version, page.waiting, page.batches.count < 500 else {
                throw unavailable
            }
            let instant = try timestamp(plan.completed, on: page, now: now)
            var items = [WorkItem]()
            for action in plan.actions {
                guard latest.rows.indices.contains(action.row.index) else { throw unavailable }
                let row = latest.rows[action.row.index]
                guard action.mark != .blank, row.id == action.id, row.status == .ready,
                      let task = row.task, task == action.row.task,
                      try task.nextRepeat(ifCompletedAt: instant, calendar: calendar) == action.next else {
                    throw unavailable
                }
                items.append(task)
            }
            let triage = Triage(database: database, calendar: calendar)
            let group = try triage.change(.completed(true), on: items, now: instant)
            guard group.count == items.count else { throw unavailable }
            let changes = try zip(group.changes, plan.actions).map { change, action -> PaperChecklist.Batch.Change in
                guard change.after.id == action.id, change.after.completedAt == instant,
                      change.spawned?.day == action.next?.day,
                      change.spawned?.minute == action.next?.minute,
                      change.spawned?.deadline == action.next?.deadline else { throw unavailable }
                let created = try change.spawned.map { try sequence(WorkItem.self, $0.id) }
                return .init(id: action.id, written: try sequence(WorkItem.self, action.id), spawned: created)
            }
            let batch = PaperChecklist.Batch(id: UUID(), submitted: Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)),
                                             completed: instant, changes: changes, undone: nil)
            page.batches.append(batch)
            page.revision = UUID()
            try page.validate()
            try database.save(page)
            return batch
        }
    }

    /// Reconstruct only the two fields changed by completion. A row version
    /// rejects an edit and revert. No copy of the original task is kept.
    public func undo(_ batch: PaperChecklist.Batch, on review: PaperReturnReview) throws {
        try database.transaction {
            let policy = try PaperReturnPolicy.read(database)
            let latest = try current(review.page.id)
            var page = latest.page
            guard latest.version == review.version, page == review.page,
                  let index = page.batches.firstIndex(of: batch), batch.undone == nil else { throw unavailable }
            let conflict = DaymarkError("A completed task or its next occurrence changed. The whole group was kept.")
            var changes = [Triage.Receipt]()
            var spawned = Set<UUID>()
            for change in batch.changes {
                guard let row = latest.rows.first(where: { $0.id == change.id }), row.status == .confirmed,
                      let after = row.task, after.completedAt == batch.completed,
                      try sequence(WorkItem.self, change.id) == change.written else { throw conflict }
                var before = after
                before.completedAt = nil
                var generated: WorkItem?
                if let created = change.spawned {
                    guard let nextID = after.nextID, let next = try database.get(WorkItem.self, id: nextID),
                          try policy.readable(next, in: database), try sequence(WorkItem.self, nextID) == created,
                          !next.isDone, next.nextID == nil, next.createdAt == batch.completed,
                          spawned.insert(nextID).inserted else { throw conflict }
                    generated = next
                    before.nextID = nil
                }
                changes.append(.init(before: before, after: after, spawned: generated))
            }
            if !spawned.isEmpty, let lastWrite = batch.changes.map(\.written).max() {
                let identifiers = spawned.map { $0.uuidString }
                // Catch newer references in modules unknown to Triage, even
                // when another checklist was saved after the last review.
                let linked = identifiers.map { _ in "instr(upper(json), ?) > 0" }.joined(separator: " OR ")
                let statement = "SELECT 1 FROM records WHERE seq > ? AND (\(linked)) LIMIT 1"
                try database.memoryQuery(statement, [String(lastWrite)] + identifiers) { _ in
                    throw DaymarkError("New work links to the next occurrence. The whole group was kept.")
                }
            }
            try Triage(database: database, calendar: calendar).undo(.init(changes: changes))
            for change in batch.changes {
                guard let slot = page.slots.firstIndex(where: { $0.id == change.id }) else { throw unavailable }
                page.slots[slot].sequence = try sequence(WorkItem.self, change.id)
            }
            page.batches[index].undone = Date()
            page.revision = UUID()
            try database.save(page)
        }
    }
}
