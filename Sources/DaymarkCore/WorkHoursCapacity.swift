import Foundation

/// Free clock minutes before placing untimed tasks. Overlapping tasks, calendar
/// events and off-hours are never subtracted twice. Open slots retain minute
/// precision for manual placement. Auto-planning rounds starts to 15 minutes.
public struct WorkHoursCapacity: Equatable, Sendable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let off: Bool
    public let ended: Bool
    public let totalMinutes: Int
    public let breakMinutes: Int
    public let remainingMinutes: Int
    public let slots: [Range<Int>]
    public var openMinutes: Int { slots.reduce(0) { $0 + $1.count } }
    public var longestOpening: Int { slots.map(\.count).max() ?? 0 }
    public var busyMinutes: Int { remainingMinutes - openMinutes }

    public func firstOpening(duration: Int, roundedTo step: Int = 15) -> Int? {
        guard (1...1440).contains(duration), (1...1440).contains(step) else { return nil }
        for slot in slots {
            let start = ((slot.lowerBound + step - 1) / step) * step
            if start + duration <= slot.upperBound { return start }
        }
        return nil
    }
}

extension Planner {
    public func capacities(tasks: [WorkItem], request: PlannerRequest) -> [WorkHoursCapacity] {
        guard request.valid else { return [] }
        let first = calendar.startOfDay(for: request.day)
        let span = days(starting: addingDays(-1, to: first), count: request.days + 2, tasks: tasks)
        let today = calendar.startOfDay(for: request.now)
        return (1...request.days).map { index in
            let day = span[index]
            let rule = request.rule(for: day.date, calendar: calendar)
            let off = !rule.working || (request.skipWeekends && calendar.isDateInWeekend(day.date))
            let allowed = off ? [] : rule.intervals
            let clocks = clockWindows(on: day.date, now: request.now, today: today)
            let all = intersect(allowed, clocks.all)
            let remaining = intersect(allowed, clocks.remaining)
            let full = off ? 0 : intersect([rule.start..<rule.end], clocks.all).reduce(0) { $0 + $1.count }
            let total = all.reduce(0) { $0 + $1.count }
            let left = remaining.reduce(0) { $0 + $1.count }
            let previousEnd = span[index - 1].blocks.map(\.end).max() ?? 0
            let nextStart = span[index + 1].blocks.first?.start ?? 1440
            let lower = max(0, previousEnd + request.gap - 1440)
            let upper = min(1440, 1440 + nextStart - request.gap)
            let free = lower >= upper ? [] : day.freeSlots(in: lower..<upper, gap: request.gap)
            return WorkHoursCapacity(date: day.date, off: off, ended: day.date < today || (total > 0 && left == 0),
                                     totalMinutes: total, breakMinutes: full - total, remainingMinutes: left,
                                     slots: intersect(remaining, free))
        }
    }

    /// One lane per minute, even during an autumn clock change. If the first
    /// occurrence has elapsed, a repeated clock hour must not suggest a past start.
    private func clockWindows(on date: Date, now: Date, today: Date) -> (all: [Range<Int>], remaining: [Range<Int>]) {
        let tomorrow = addingDays(1, to: date)
        if tomorrow.timeIntervalSince(date) == 86_400 && minute(of: date) == 0 {
            let all = [0..<1440]
            if date < today { return (all, []) }
            if date > today { return (all, all) }
            let first = Int(ceil(now.timeIntervalSince(date) / 60))
            return (all, first < 1440 ? [max(0, first)..<1440] : [])
        }
        var all: [Range<Int>] = []
        var remaining: [Range<Int>] = []
        var cursor = date
        var highest = -1
        func append(_ minute: Int, to windows: inout [Range<Int>]) {
            if let last = windows.last, last.upperBound == minute {
                windows[windows.count - 1] = last.lowerBound..<(minute + 1)
            } else { windows.append(minute..<(minute + 1)) }
        }
        while cursor < tomorrow {
            let current = minute(of: cursor)
            if current > highest {
                append(current, to: &all)
                if cursor >= now { append(current, to: &remaining) }
                highest = current
            }
            cursor = cursor.addingTimeInterval(60)
        }
        return (all, remaining)
    }

    private func intersect(_ lhs: [Range<Int>], _ rhs: [Range<Int>]) -> [Range<Int>] {
        var a = 0, b = 0
        var result: [Range<Int>] = []
        while a < lhs.count, b < rhs.count {
            let left = lhs[a], right = rhs[b]
            let lower = max(left.lowerBound, right.lowerBound)
            let upper = min(left.upperBound, right.upperBound)
            if lower < upper { result.append(lower..<upper) }
            if left.upperBound < right.upperBound { a += 1 } else { b += 1 }
        }
        return result
    }

    /// Revalidate exactly what was reviewed. Fresh task reads, current time,
    /// work rules and a fresh in-memory busy overlay participate in the same
    /// validation. External events never go into SQLite.
    public func applyReviewed(_ changes: [PlannerChange], request: PlannerRequest, to db: Database,
                              calendarBlocks: [WorkItem] = [], now: Date? = nil) throws {
        guard !changes.isEmpty else { return }
        try db.transaction {
            guard request.valid, request.profile == (try WorkHours.active(in: db)) else {
                throw DaymarkError("Working hours changed. Review the plan again.")
            }
            guard calendarBlocks.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
                throw DaymarkError("Calendar availability is incomplete. Refresh the plan.")
            }
            let tasks = try db.all(WorkItem.self)
            var fresh = request
            fresh.now = now ?? Date()
            let latest = preview(tasks: tasks + calendarBlocks, request: fresh)
            guard try Database.encoder().encode(latest.changes) == Database.encoder().encode(changes) else {
                throw DaymarkError("The available time or task list changed. Review the plan again.")
            }
            try apply(changes, to: db)
        }
    }

    public func hoursWarning(for item: WorkItem, workHours: WorkHours?) -> String? {
        guard let profile = workHours, profile.enabled, let day = item.day, let minute = item.minute,
              (0..<1440).contains(minute), (1...1440).contains(item.duration) else { return nil }
        let schedule = profile.hours(on: day, calendar: calendar)
        let end = minute + item.duration
        guard schedule.working, schedule.start <= minute, end <= schedule.end else {
            return "This block falls outside working hours."
        }
        if let overlap = schedule.breaks.first(where: { minute < $0.end && end > $0.start }) {
            return "This block overlaps a protected break (\(overlap.title))."
        }
        return nil
    }
}

extension PlannerRequest {
    var profile: WorkHours? { workHours?.enabled == true ? workHours : nil }

    func rule(for day: Date, calendar: Calendar) -> WorkHoursDay {
        profile?.hours(on: day, calendar: calendar) ?? WorkHoursDay(start: start, end: end)
    }
}

extension Planner {
    /// Recheck a single proposed slot against current tasks and the calendar
    /// overlay before saving. An earlier slot opening up does not invalidate a
    /// later one that is still available.
    public func checkOpening(_ change: PlannerChange, tasks: [WorkItem], request: PlannerRequest,
                             now: Date = Date()) throws {
        guard request.valid, let date = change.after.day, let minute = change.after.minute,
              (0..<1440).contains(minute), (1...1440).contains(change.after.duration),
              !isLate(change.after) else {
            throw DaymarkError("Choose a valid time within the deadline.")
        }
        try TaskDependencies(tasks).checkTime(change.after, planner: self, now: now)
        var fresh = request
        fresh.now = now
        let days = capacities(tasks: tasks.filter { $0.id != change.id }, request: fresh)
        guard let day = days.first(where: { calendar.isDate(date, inSameDayAs: $0.date) }),
              day.slots.contains(where: { $0.contains(minute) && minute + change.after.duration <= $0.upperBound })
        else { throw DaymarkError("That opening changed. Find another time before saving.") }
    }

    public func moveWarnings(_ change: PlannerChange, tasks: [WorkItem], workHours: WorkHours?,
                             now: Date = Date(), returnWindows: [ReturnWindow] = []) -> [String] {
        var result = warnings(for: change.after, tasks: tasks, workHours: workHours)
        if change.before.day != change.after.day || change.before.minute != change.after.minute,
           let day = change.after.day, let minute = change.after.minute, let proposed = date(on: day, minute: minute),
           proposed < now {
            result.insert("This start time has passed.", at: 0)
        }
        if change.before != change.after, returnWindows.contains(where: { $0.taskIDs.contains(change.id) }) {
            result.insert("This task is one of two reserved visits. Check the return window after moving it.", at: 0)
        }
        return result
    }
}
