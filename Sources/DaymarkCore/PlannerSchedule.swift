import Foundation

/// A window of one to 31 calendar days. A task with an assigned date stays on
/// that date. Undated tasks can take any available slot within their deadline.
public struct PlannerRequest: Equatable, Codable, Sendable {
    public var day: Date
    public var now: Date
    public var days: Int
    public var start: Int
    public var end: Int
    public var gap: Int
    public var skipWeekends: Bool
    public var includeBacklog: Bool
    public var excluded: Set<UUID>
    public var workHours: WorkHours?

    public init(day: Date, now: Date = Date(), days: Int = 1, start: Int = 540, end: Int = 1020,
                gap: Int = 0, skipWeekends: Bool = false, includeBacklog: Bool = true, excluded: Set<UUID> = [],
                workHours: WorkHours? = nil) {
        self.day = day
        self.now = now
        self.days = days
        self.start = start
        self.end = end
        self.gap = gap
        self.skipWeekends = skipWeekends
        self.includeBacklog = includeBacklog
        self.excluded = excluded
        self.workHours = workHours
    }

    public var valid: Bool {
        (1...31).contains(days) && start >= 0 && end <= 1440 && start < end && (0...1440).contains(gap)
            && profile?.issue == nil
    }
}

public struct PlannerChange: Equatable, Codable, Identifiable, Sendable {
    public var id: UUID { before.id }
    public let before: WorkItem
    public let after: WorkItem

    public init(_ item: WorkItem, day: Date?, minute: Int?, duration: Int? = nil) {
        before = item
        var updated = item
        updated.day = day
        updated.minute = minute
        updated.duration = duration ?? item.duration
        after = updated
    }

    public var reversed: PlannerChange { .init(after, day: before.day, minute: before.minute, duration: before.duration) }
}

public struct PlannerDeferred: Equatable, Codable, Identifiable, Sendable {
    public var id: UUID { item.id }
    public let item: WorkItem
    public let reason: String
}

public struct PlannerPreview: Equatable, Codable, Sendable {
    public let changes: [PlannerChange]
    public let deferred: [PlannerDeferred]
}

extension Planner {
    /// Find an opening for one edited task. Other undated and untimed records
    /// still explain dependencies, even though we must not schedule them here.
    public func opening(for target: WorkItem, tasks: [WorkItem], request: PlannerRequest) -> PlannerPreview {
        var request = request
        var records = tasks.filter { $0.id != target.id }
        request.excluded = Set(records.lazy.filter { !$0.isDone && $0.minute == nil }.map(\.id))
        var candidate = target
        candidate.minute = nil
        records.append(candidate)
        return preview(tasks: records, request: request, manual: target.id)
    }

    /// Deterministic first-fit planning, in quarter-hour increments. Existing time
    /// blocks stay fixed. A person can exclude a lower-value suggestion and rerun.
    public func preview(tasks: [WorkItem], request: PlannerRequest) -> PlannerPreview {
        preview(tasks: tasks, request: request, manual: nil)
    }
    private func preview(tasks: [WorkItem], request: PlannerRequest, manual: UUID?) -> PlannerPreview {
        let first = calendar.startOfDay(for: request.day)
        let last = addingDays(min(31, max(1, request.days)), to: first)
        let today = calendar.startOfDay(for: request.now)
        let candidates = tasks.filter { item in
            guard !item.isDone, item.id == manual || item.progress != .hold, !request.excluded.contains(item.id) else { return false }
            guard let day = item.day else { return request.includeBacklog }
            return item.minute == nil && day >= first && day < last
        }.sorted(by: Self.order)
        guard request.valid else {
            return PlannerPreview(changes: [], deferred: candidates.map {
                .init(item: $0, reason: "Choose a valid planning window.")
            })
        }

        let plan = capacities(tasks: tasks, request: request)
        var available = plan.map(\.slots)
        let maximum = plan.map(\.totalMinutes).max() ?? 0
        var placed: [PlannerChange] = []
        var deferred: [PlannerDeferred] = []
        let graph = tasks.contains(where: { !$0.waitsFor.isEmpty }) ? TaskDependencies(tasks) : nil
        var assignments = [UUID: WorkItem]()
        for item in TaskDependencies.planningOrder(candidates) {
            let bounds = graph?.window(for: item, planner: self, assignments: assignments, now: request.now) ?? DependencyWindow()
            let assigned = item.day.map(calendar.startOfDay(for:))
            let deadline = item.deadline.map(calendar.startOfDay(for:)) ?? .distantFuture
            let reason: String?
            if !(1...1440).contains(item.duration) {
                reason = "Set an estimate between 1 minute and 24 hours."
            } else if let warning = bounds.problem {
                reason = warning
            } else if deadline < max(assigned ?? first, today) {
                reason = "The deadline falls before this plan."
            } else if last <= today || (assigned ?? today) < today {
                reason = "The selected date has passed."
            } else if request.skipWeekends, let assigned, calendar.isDateInWeekend(assigned) {
                reason = "This task is on a weekend."
            } else if let assigned, plan.first(where: { $0.date == assigned })?.off == true {
                reason = "This date is a day off."
            } else if let assigned, plan.first(where: { $0.date == assigned })?.ended == true {
                reason = "Working hours have ended."
            } else if plan.allSatisfy({ $0.ended || $0.off }), maximum > 0 {
                reason = "Working hours have ended."
            } else if maximum == 0 {
                reason = "No working time in this plan."
            } else if item.duration > maximum {
                reason = "The estimate exceeds a full workday."
            } else { reason = nil }
            if let reason {
                deferred.append(.init(item: item, reason: reason))
                continue
            }

            var proposal: PlannerChange?
            search: for index in plan.indices {
                let date = plan[index].date
                guard date <= deadline, assigned == nil || assigned == date else { continue }
                for interval in available[index] {
                    guard let window = bounds.clipped(interval, on: date) else { continue }
                    let start = ((window.lowerBound + 14) / 15) * 15
                    let finish = start + item.duration
                    guard finish <= window.upperBound else { continue }
                    proposal = PlannerChange(item, day: date, minute: start)
                    // Apply the buffer across break boundaries and midnight too.
                    // The next task may have an earlier assigned date.
                    let lower = start - request.gap, upper = finish + request.gap
                    available[index] = removing(lower..<upper, from: available[index])
                    if index > 0 && lower < 0 {
                        available[index - 1] = removing((1440 + lower)..<1440, from: available[index - 1])
                    }
                    if index + 1 < available.count && upper > 1440 {
                        available[index + 1] = removing(0..<(upper - 1440), from: available[index + 1])
                    }
                    break search
                }
            }
            if let proposal {
                if graph != nil { assignments[item.id] = proposal.after }
                placed.append(proposal)
            } else {
                let reason: String
                if bounds.earliest != nil || bounds.latest != nil {
                    reason = "No opening fits the order of the linked tasks."
                } else { reason = deadline < last ? "No opening before the deadline." : "No opening long enough." }
                deferred.append(.init(item: item, reason: reason))
            }
        }
        return PlannerPreview(changes: placed.sorted { lhs, rhs in
            WorkItem.plannedOrder(lhs.after, rhs.after)
        }, deferred: deferred)
    }

    private func removing(_ occupied: Range<Int>, from slots: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for slot in slots {
            if !occupied.overlaps(slot) { result.append(slot); continue }
            if slot.lowerBound < occupied.lowerBound { result.append(slot.lowerBound..<occupied.lowerBound) }
            if slot.upperBound > occupied.upperBound { result.append(occupied.upperBound..<slot.upperBound) }
        }
        return result
    }

    /// A human can choose to keep a conflicting move. Automatic planning never does.
    public func warnings(for item: WorkItem, tasks: [WorkItem], workHours: WorkHours? = nil) -> [String] {
        guard let day = item.day else { return [] }
        var warnings = [String]()
        if !item.waitsFor.isEmpty || tasks.contains(where: { $0.waitsFor.contains(item.id) }) {
            let bounds = TaskDependencies(tasks).window(for: item, planner: self)
            if let issue = bounds.conflict ?? (item.minute == nil ? nil : bounds.problem) { warnings.append(issue) }
        }
        if let warning = hoursWarning(for: item, workHours: workHours) { warnings.append(warning) }
        if isLate(item) { warnings.append("This falls after the deadline.") }
        guard let start = item.minute, (0..<1440).contains(start), (1...1440).contains(item.duration) else {
            return warnings
        }
        let end = start + item.duration
        let dates = days(starting: day, count: end > 1440 ? 2 : 1, tasks: tasks)
        var seen = Set<UUID>()
        for (offset, agenda) in dates.enumerated() {
            for block in agenda.blocks where block.id != item.id {
                if start < offset * 1440 + block.end, end > offset * 1440 + block.start,
                   seen.insert(block.id).inserted {
                    warnings.append("Overlaps “\(block.item.title)”.")
                }
            }
        }
        return warnings
    }

    /// Recheck the records inside a write transaction. An edit made by another
    /// window, a CLI or an agent can't be overwritten by an older preview.
    /// A manual move with reviewed warnings may change a linked visit.
    /// An automatic move or an older Undo cannot break a newer reservation.
    public func apply(_ changes: [PlannerChange], to db: Database, allowConflicts: Bool = false,
                      reviewedVisits: [ReturnWindow] = []) throws {
        guard !changes.isEmpty else { return }
        try db.transaction {
            let moving = Set(changes.lazy.filter { $0.before != $0.after }.map(\.id))
            let expected = reviewedVisits.filter { !moving.isDisjoint(with: $0.taskIDs) }
            let current = try db.all(ReturnWindow.self).filter { !moving.isDisjoint(with: $0.taskIDs) }
            guard current.count == expected.count, current.allSatisfy(expected.contains) else {
                throw DaymarkError("A reserved visit needs review. Check the task in Planner before changing its time.")
            }
            var updated = [UUID: WorkItem]()
            for change in changes {
                let id = change.id, after = change.after
                guard updated[id] == nil, (1...1440).contains(after.duration),
                      PlannerChange(change.before, day: after.day, minute: after.minute, duration: after.duration) == change
                else { throw DaymarkError("Invalid schedule change. Please refresh the plan.") }
                if let minute = after.minute, after.day.flatMap({ date(on: $0, minute: minute) }) == nil {
                    throw DaymarkError("This time doesn’t exist on the selected date. Choose another start time.")
                }
                guard let actual = try db.get(WorkItem.self, id: id), try sameRecord(change.before, actual) else {
                    throw DaymarkError("“\(change.before.title)” changed. Review the latest schedule and try again.")
                }
                updated[id] = after
            }
            if !allowConflicts {
                // Test the final state, allowing multiple tasks to exchange slots in one transaction.
                let tasks = try db.all(WorkItem.self).map { updated[$0.id] ?? $0 }
                var affected = Set<Date>()
                let graph = tasks.contains(where: { !$0.waitsFor.isEmpty }) ? TaskDependencies(tasks) : nil
                for item in updated.values {
                    try graph?.checkTime(item, planner: self)
                    guard !isLate(item) else { throw DaymarkError("“\(item.title)” falls after its deadline.") }
                    if let day = item.day, let minute = item.minute {
                        affected.insert(calendar.startOfDay(for: day))
                        if minute + item.duration > 1440 { affected.insert(addingDays(1, to: day)) }
                    }
                }
                for date in affected {
                    if let block = day(date, tasks: tasks).blocks.first(where: { $0.hasConflict && updated[$0.id] != nil }) {
                        throw DaymarkError("“\(block.item.title)” overlaps another task. Review the plan and try again.")
                    }
                }
            }
            for change in changes { try db.save(change.after) }
        }
    }

    // SQLite stores ISO 8601 dates at second precision. A newly created task
    // can still carry subsecond timestamps in the app that created it.
    private func sameRecord(_ original: WorkItem, _ stored: WorkItem) throws -> Bool {
        if original == stored { return true }
        return try Database.encoder().encode(original) == Database.encoder().encode(stored)
    }
}
