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

    public init(day: Date, now: Date = Date(), days: Int = 1, start: Int = 540, end: Int = 1020,
                gap: Int = 0, skipWeekends: Bool = false, includeBacklog: Bool = true, excluded: Set<UUID> = []) {
        self.day = day
        self.now = now
        self.days = days
        self.start = start
        self.end = end
        self.gap = gap
        self.skipWeekends = skipWeekends
        self.includeBacklog = includeBacklog
        self.excluded = excluded
    }

    public var valid: Bool {
        (1...31).contains(days) && start >= 0 && end <= 1440 && start < end && (0...1440).contains(gap)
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
    /// Deterministic first-fit planning, in quarter-hour increments. Existing time
    /// blocks stay fixed. A person can exclude a lower-value suggestion and rerun.
    public func preview(tasks: [WorkItem], request: PlannerRequest) -> PlannerPreview {
        let first = calendar.startOfDay(for: request.day)
        let last = addingDays(min(31, max(1, request.days)), to: first)
        let today = calendar.startOfDay(for: request.now)
        let candidates = tasks.filter { item in
            guard !item.isDone, !request.excluded.contains(item.id) else { return false }
            guard let day = item.day else { return request.includeBacklog }
            return item.minute == nil && day >= first && day < last
        }.sorted(by: Self.order)
        guard request.valid else {
            return PlannerPreview(changes: [], deferred: candidates.map {
                .init(item: $0, reason: "Choose a valid planning window.")
            })
        }

        let now = minute(of: request.now)
        let startAfterNow = now + (calendar.component(.second, from: request.now) == 0 ? 0 : 1)
        let plan = days(starting: first, count: request.days, tasks: tasks)
        var available = plan.map { day -> [Range<Int>] in
            if day.date < today || (request.skipWeekends && calendar.isDateInWeekend(day.date)) { return [] }
            let from = day.date == today ? max(startAfterNow, request.start) : request.start
            guard from < request.end else { return [] }
            return day.freeSlots(in: from..<request.end, gap: request.gap)
        }
        var placed: [PlannerChange] = []
        var deferred: [PlannerDeferred] = []
        for item in candidates {
            let assigned = item.day.map(calendar.startOfDay(for:))
            let deadline = item.deadline.map(calendar.startOfDay(for:)) ?? .distantFuture
            let reason: String?
            if !(1...1440).contains(item.duration) {
                reason = "Set an estimate between 1 minute and 24 hours."
            } else if deadline < max(assigned ?? first, today) {
                reason = "The deadline falls before this plan."
            } else if last <= today || (assigned ?? today) < today {
                reason = "The selected date has passed."
            } else if request.skipWeekends, let assigned, calendar.isDateInWeekend(assigned) {
                reason = "This task is on a weekend."
            } else if item.duration > request.end - request.start {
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
                for (position, window) in available[index].enumerated() {
                    var start = ((window.lowerBound + 14) / 15) * 15
                    // Spring-forward days can skip a local clock time.
                    while start + item.duration <= window.upperBound, self.date(on: date, minute: start) == nil {
                        start += 15
                    }
                    let finish = start + item.duration
                    guard finish <= window.upperBound else { continue }
                    proposal = PlannerChange(item, day: date, minute: start)
                    // Before this start the window contains no usable quarter-hour slot.
                    if finish + request.gap < window.upperBound {
                        available[index][position] = (finish + request.gap)..<window.upperBound
                    } else { available[index].remove(at: position) }
                    break search
                }
            }
            if let proposal { placed.append(proposal) }
            else {
                let reason = deadline < last ? "No opening before the deadline." : "No opening long enough."
                deferred.append(.init(item: item, reason: reason))
            }
        }
        return PlannerPreview(changes: placed.sorted { lhs, rhs in
            WorkItem.plannedOrder(lhs.after, rhs.after)
        }, deferred: deferred)
    }

    /// A human can choose to keep a conflicting move. Automatic planning never does.
    public func warnings(for item: WorkItem, tasks: [WorkItem]) -> [String] {
        guard let day = item.day else { return [] }
        var warnings = [String]()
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
    public func apply(_ changes: [PlannerChange], to db: Database, allowConflicts: Bool = false) throws {
        guard !changes.isEmpty else { return }
        try db.transaction {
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
                for item in updated.values {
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
