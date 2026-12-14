import Foundation

/// A bounded search outside the proposed break. 'Later' marks an opening that
/// would violate a deadline. Those times never enter the applicable changes.
public struct TogetherMoves: Sendable, Equatable {
    public struct Open: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let reason: String
        public let later: Date?
        public let duration: Int
    }
    public let changes: [PlannerChange]
    public let unresolved: [Open]
    public let warning: String?
    public var lateMinutes: Int {
        unresolved.reduce(0) { $0 + ($1.later == nil ? 0 : $1.duration) }
    }
    public var canReview: Bool { warning == nil && !changes.isEmpty && unresolved.isEmpty }
    public static let reach = 7
}

extension TogetherBoard {
    public func preview(start: Date) -> TogetherMoves {
        func unavailable(_ text: String) -> TogetherMoves { .init(changes: [], unresolved: [], warning: text) }
        guard let span = option(start), !span.expired else { return unavailable("Choose a current or future break.") }
        guard schedule.checkWork else { return unavailable("Enable Planner and Tasks to check work.") }
        guard span.checked else { return unavailable("Calendar coverage is incomplete for these dates.") }
        guard !span.work.isEmpty else {
            return .init(changes: [], unresolved: [], warning: span.unresolvedDue.isEmpty ? nil : "Review the open deadlines first.")
        }
        guard span.work.count <= 96 else { return unavailable("Review these dates in Planner. The preview covers up to 96 blocks.") }

        let planner = schedule.planner, calendar = planner.calendar, context = schedule.context
        let reach = TogetherMoves.reach
        let first = planner.addingDays(-reach, to: span.start)
        let length = 2 * reach + plan.length
        let request = PlannerRequest(day: first, now: schedule.now, days: length, start: context.start,
                                     end: context.end, gap: context.gap, workHours: schedule.hours)
        guard request.valid, let owner = plan.people.first else { return unavailable("Check your working hours in Planner.") }
        let available = (-1...length).allSatisfy { context.checked(planner.addingDays($0, to: first)) }
        guard available else { return unavailable("Calendar coverage is incomplete around the break.") }
        var warning: String?
        if span.busy + span.unknown + span.over > 0 {
            warning = "Resolve leave and availability before moving work."
        } else if span.blocked > 0 {
            warning = "A fixed commitment overlaps these dates."
        } else if !span.unresolvedDue.isEmpty {
            warning = "Review unscheduled or late deadlines before moving work."
        }

        let movable = Set(span.work.lazy.filter { $0.lock == nil }.map(\.id))
        guard !movable.isEmpty else { return unavailable(warning ?? "These commitments are fixed.") }
        let graph = dependencies
        let tasks = TaskDependencies.planningOrder(movable.compactMap { graph.items[$0] }.sorted(by: Planner.order))
        let fixed = self.nearby.filter { !movable.contains($0.id) } + context.busy
        let free = planner.capacities(tasks: fixed, request: request)
        var slots = [[Range<Int>]]()
        for day in free {
            let mayWork = (day.date < span.start || day.date > span.last) &&
                plan.mark(for: owner, on: day.date, hours: schedule.hours, calendar: calendar) == .work
            slots.append(mayWork ? day.slots : [])
        }

        // Try nearest days first. A second pass preferring earlier slots can
        // fit a prerequisite before a dependent where the first pass cannot.
        func search(earlier: Bool) -> TogetherMoves {
            var windows = slots
            var assignments = [UUID: WorkItem]()
            var changes = [PlannerChange]()
            var unresolved = [TogetherMoves.Open]()
            for task in tasks { assignments[task.id] = PlannerChange(task, day: nil, minute: nil).after }
            for task in tasks {
                let bounds = graph.window(for: task, planner: planner, assignments: assignments, now: schedule.now)
                var later: Date?
                func deferTask(_ text: String) {
                    unresolved.append(.init(id: task.id, reason: text, later: later, duration: task.duration))
                }
                if bounds.problem != nil {
                    deferTask("Check prerequisite")
                    continue
                }
                let source = calendar.dateComponents([.day], from: first, to: task.day ?? span.start).day ?? reach
                let order = earlier ? Array(free.indices) : free.indices.sorted {
                    let lhs = abs($0 - source), rhs = abs($1 - source)
                    return lhs == rhs ? $0 < $1 : lhs < rhs
                }
                var placement: (day: Int, minute: Int)?
                days: for index in order {
                    let date = free[index].date
                    for slot in windows[index] {
                        guard let usable = bounds.clipped(slot, on: date) else { continue }
                        let minute = (usable.lowerBound + 14) / 15 * 15
                        guard minute + task.duration <= usable.upperBound else { continue }
                        if let limit = task.deadline, date > limit {
                            later = min(date, later ?? date)
                            continue days
                        }
                        placement = (index, minute)
                        break days
                    }
                }
                guard let placement else {
                    deferTask(later == nil ? "No slot found" : "Past deadline")
                    continue
                }
                let change = PlannerChange(task, day: free[placement.day].date, minute: placement.minute)
                assignments[task.id] = change.after
                changes.append(change)
                // A gap may extend past midnight onto either adjacent date.
                for index in max(0, placement.day - 1)...min(free.count - 1, placement.day + 1) {
                    let center = placement.minute + (placement.day - index) * 1440
                    let low = center - context.gap, high = center + task.duration + context.gap
                    var remaining = [Range<Int>]()
                    for window in windows[index] {
                        if window.lowerBound < low { remaining.append(window.lowerBound..<min(low, window.upperBound)) }
                        if window.upperBound > high { remaining.append(max(high, window.lowerBound)..<window.upperBound) }
                    }
                    windows[index] = remaining
                }
            }
            return .init(changes: changes, unresolved: unresolved, warning: warning)
        }

        let nearby = search(earlier: false)
        guard tasks.count > 1, !nearby.unresolved.isEmpty else { return nearby }
        let early = search(earlier: true)
        return early.unresolved.count < nearby.unresolved.count ? early : nearby
    }
}
