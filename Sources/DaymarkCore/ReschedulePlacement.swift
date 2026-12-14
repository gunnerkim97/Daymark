import Foundation

struct RescheduleContext {
    typealias Row = Reschedule.Row
    typealias Cause = Reschedule.Cause

    let planner: Planner
    let options: Reschedule.Options
    let request: PlannerRequest
    let graph: TaskDependencies

    struct Candidate {
        var id: UUID { item.id }
        let item: WorkItem
        let causes: [Cause]
        let lock: String?
    }

    func candidates(in blocks: [WorkItem], archived: Set<UUID>, active: Set<UUID>, visits: Set<UUID> = []) -> [Candidate] {
        let day = options.day
        let report = planner.days(starting: day, count: 2, tasks: blocks)
        let spill = Set(report[1].blocks.lazy.filter { $0.continuesFromYesterday && $0.hasConflict }.map(\.id))
        let rule = request.rule(for: day, calendar: planner.calendar)
        let off = !rule.working || (request.skipWeekends && planner.calendar.isDateInWeekend(day))
        var list: [Candidate] = []
        for entry in report[0].blocks {
            let item = entry.item
            guard !entry.continuesFromYesterday, !item.isDone, !CalendarBusySpan.isBlock(item.id) else { continue }
            var causes: [Cause] = []
            var lock: String?
            if let start = planner.date(on: day, minute: entry.start) {
                if start < request.now {
                    causes.append(hasEnded(item) ? .missed : .inProgress)
                } else if day == request.day && entry.start < (options.resume ?? 0) {
                    causes.append(.interrupted)
                }
            } else {
                causes.append(.invalidTime)
                lock = "Choose a valid original time in task details first."
            }
            if entry.hasConflict || spill.contains(item.id) { causes.append(.overlap) }
            if off || entry.start < rule.start || entry.end > rule.end || entry.continuesTomorrow {
                causes.append(.outsideHours)
            } else if rule.breaks.contains(where: { entry.start < $0.end && entry.end > $0.start }) {
                causes.append(.onBreak)
            }
            if !item.waitsFor.isEmpty || graph.hasDependents(item.id) {
                let order = graph.window(for: item, planner: planner, now: request.now)
                if order.problem != nil || order.conflict != nil { causes.append(.dependency) }
            }
            if entry.isLate { causes.append(.late) }
            if causes.isEmpty { continue }
            if item.projectID.map(archived.contains) == true { lock = "Restore the archived project first." }
            if visits.contains(item.id) { lock = "This visit is reserved. Review both appointments before moving it." }
            if active.contains(item.id) { lock = "Finish the active focus session first." }
            list.append(Candidate(item: item, causes: causes, lock: lock))
        }
        return list
    }

    /// A block that began in the first instance of a repeated hour may have
    /// ended even though the current local clock reads an earlier minute.
    private func hasEnded(_ item: WorkItem) -> Bool {
        guard let day = item.day, let start = item.minute, (1...1440).contains(item.duration) else { return false }
        let finish = start + item.duration
        let date = finish < 1440 ? day : planner.addingDays(1, to: day)
        let minute = finish % 1440
        let end = planner.date(on: date, minute: minute) ?? planner.calendar.date(
            bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date,
            matchingPolicy: .nextTime, repeatedTimePolicy: .first)
        return end.map { $0 <= request.now } ?? false
    }

    func arrange(_ candidates: [Candidate], selected: Set<UUID>, blocks: [WorkItem]) -> [Row] {
        // Keep one existing time where moving its conflicting neighbor will
        // suffice. Prefer the more urgent appointment, then place interrupted
        // work. An eligible prerequisite always precedes its dependent.
        let anchors = Set(candidates.lazy.filter { $0.causes == [.overlap] }.map(\.id))
        let wanted = candidates.filter { selected.contains($0.id) }.map(\.item).sorted { a, b in
            let aHeld = anchors.contains(a.id), bHeld = anchors.contains(b.id)
            if aHeld != bHeld { return aHeld }
            if a.deadline != b.deadline || a.priority != b.priority { return Planner.order(a, b) }
            if a.minute != b.minute { return (a.minute ?? 0) < (b.minute ?? 0) }
            return Planner.order(a, b)
        }
        var movable = TaskDependencies.planningOrder(wanted)
        var unable: [UUID: String] = [:]
        var edits: [UUID: PlannerChange] = [:]

        // A failed proposal leaves its original slot occupied. Restore that
        // reservation and its order constraints, then recompute the rest. Every
        // retry fixes at least one more block, never more than selectionLimit.
        while !movable.isEmpty {
            let moving = Set(movable.map(\.id))
            let held = blocks.filter { !moving.contains($0.id) }
            let capacity = planner.capacities(tasks: held, request: request)
            var available = RescheduleSlots(days: capacity, gap: options.gap)
            var assignments: [UUID: WorkItem] = [:]
            for var item in movable {
                item.minute = nil
                assignments[item.id] = item
            }
            var attempts: [UUID: PlannerChange] = [:]
            for item in movable {
                let order = graph.window(for: item, planner: planner, assignments: assignments, now: request.now)
                let problem: String?
                if let warning = order.problem { problem = warning }
                else if item.waitsFor.contains(where: { id in
                    guard let required = assignments[id] ?? graph.items[id] else { return true }
                    return !required.isDone && hasEnded(required)
                }) { problem = "Complete or replan the earlier prerequisite first." }
                else { problem = nil }
                if let problem {
                    unable[item.id] = problem
                    assignments[item.id] = item
                    continue
                }
                if let change = available.place(item, bounds: order, resume: options.resume, planner: planner) {
                    attempts[item.id] = change
                    assignments[item.id] = change.after
                } else {
                    unable[item.id] = reason(item, bounds: order, capacity: capacity)
                    assignments[item.id] = item
                }
            }
            if attempts.count == movable.count { edits = attempts; break }
            movable.removeAll { unable[$0.id] != nil }
        }
        return candidates.map { candidate in
            let task = candidate.item
            let state: Row.State
            let reason: String?
            if let lock = candidate.lock {
                state = .protected
                reason = lock
            } else if !selected.contains(task.id) {
                state = .excluded
                reason = candidate.causes.contains(.inProgress) ? "Select to move the entire block." : nil
            } else if let detail = unable[task.id] {
                state = .deferred
                reason = detail
            } else if let change = edits[task.id], change.before != change.after {
                let note = task.isOpenRepeat && task.recurrence?.remaining != 1
                    ? "Moving this occurrence may change the next repeat." : nil
                return Row(original: task, causes: candidate.causes, state: .move, explanation: note, change: change)
            } else {
                state = .retained
                reason = "This time still fits after the other changes."
            }
            return Row(original: task, causes: candidate.causes, state: state, explanation: reason, change: nil)
        }
    }

    private func reason(_ task: WorkItem, bounds: DependencyWindow, capacity: [WorkHoursCapacity]) -> String {
        if !(1...1440).contains(task.duration) { return "Set a duration of 1 minute to 24 hours." }
        if let due = task.deadline, due < request.day { return "Review the expired deadline first." }
        if let last = task.recurrence?.until, last < request.day { return "The repeat end date has passed." }
        if capacity.allSatisfy(\.off) { return "All days in this window are off." }
        if capacity.allSatisfy({ $0.ended || $0.off }) { return "Working hours have ended. Try a longer window." }
        if bounds.latest != nil || bounds.earliest != nil {
            return "No later opening fits the linked tasks in order."
        }
        let end = planner.addingDays(options.days, to: request.day)
        if let due = task.deadline, due < end { return "No later opening fits before the deadline." }
        if let last = task.recurrence?.until, last < end { return "No later opening fits before repeats end." }
        return "No later opening is long enough. Try a longer window."
    }
}

/// Start with Planner's clock-aware, break-aware openings. Update only the
/// occupied day and the neighboring days reached by the minimum gap.
private struct RescheduleSlots {
    private let days: [WorkHoursCapacity]
    private let gap: Int
    private var slots: [[Range<Int>]]

    init(days: [WorkHoursCapacity], gap: Int) {
        self.days = days
        self.slots = days.map(\.slots)
        self.gap = gap
    }

    mutating func place(_ item: WorkItem, bounds: DependencyWindow, resume: Int?, planner: Planner) -> PlannerChange? {
        guard let original = item.day, let minute = item.minute, (1...1440).contains(item.duration) else { return nil }
        let last = min(item.deadline ?? .distantFuture, item.recurrence?.until ?? .distantFuture)
        for index in days.indices {
            let day = days[index].date
            guard day <= last else { return nil }
            let sameDay = planner.calendar.isDate(original, inSameDayAs: day)
            let earliest = max(index == 0 ? resume ?? 0 : 0, sameDay ? minute : 0)
            for slot in slots[index] {
                guard let allowed = bounds.clipped(slot, on: day) else { continue }
                let lower = max(allowed.lowerBound, earliest)
                // An original 10:05 reservation may remain exactly at 10:05.
                let start = sameDay && lower == minute ? minute : ((lower + 14) / 15) * 15
                let finish = start + item.duration
                guard finish <= allowed.upperBound else { continue }
                reserve(start - gap..<finish + gap, at: index)
                let keep = sameDay && start == minute
                return PlannerChange(item, day: keep ? original : day, minute: start)
            }
        }
        return nil
    }

    private mutating func reserve(_ range: Range<Int>, at index: Int) {
        for day in max(0, index - 1)...min(index + 1, days.count - 1) {
            let offset = 1440 * (index - day)
            let low = range.lowerBound + offset, high = range.upperBound + offset
            guard low < 1440, high > 0 else { continue }
            var remaining: [Range<Int>] = []
            for slot in slots[day] {
                if low >= slot.upperBound || high <= slot.lowerBound { remaining.append(slot); continue }
                if slot.lowerBound < low { remaining.append(slot.lowerBound..<low) }
                if high < slot.upperBound { remaining.append(high..<slot.upperBound) }
            }
            slots[day] = remaining
        }
    }
}
