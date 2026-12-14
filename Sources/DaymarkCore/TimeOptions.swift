import Foundation

/// All valid start minutes for one task. Each opening is stored once, even if
/// hundreds of different start minutes fit. A user may pick any of them.
public struct TimeOptions: Sendable {
    public struct Opening: Identifiable, Sendable, Equatable {
        public var id: Int { interval.lowerBound }
        public let interval: Range<Int>
        public let starts: ClosedRange<Int>
        public let suggested: Int
    }

    public struct Day: Identifiable, Sendable {
        public let id: Date
        public let openings: [Opening]
        public let longest: Int
        public let status: Status

        public enum Status: String, Sendable {
            case available, off, ended, tooShort, booked, pastDeadline, pastRepeat, dependency
        }
    }

    public let days: [Day]
    public let problem: String?
    public let duration: Int
    public var first: Day? { days.first { !$0.openings.isEmpty } }

    /// A scheduled task can be moved without treating its own old time as busy.
    /// Only pinned blocks count here. Flexible tasks stay flexible until booked.
    public init(task: WorkItem, tasks: [WorkItem], request: PlannerRequest, planner: Planner = Planner()) throws {
        guard request.valid, (1...1440).contains(task.duration) else {
            throw DaymarkError("Use a valid date range, work schedule and duration.")
        }
        guard !task.isDone else { throw DaymarkError("Reopen this task to find a time.") }
        guard !CalendarBusySpan.isBlock(task.id) else { throw DaymarkError("Calendar events are read-only.") }
        let length = task.duration
        duration = length
        let others = tasks.filter { $0.id != task.id }
        let bounds = TaskDependencies(others).window(for: task, planner: planner, now: request.now)
        problem = bounds.problem
        let current = task.minute.flatMap { (0..<1440).contains($0) ? $0 : nil }
        let window = planner.capacities(tasks: others, request: request)
        days = try window.map { capacity in
            try Task.checkCancellation()
            let day = capacity.date
            func empty(_ status: Day.Status, longest: Int = 0) -> Day {
                Day(id: day, openings: [], longest: longest, status: status)
            }
            if let due = task.deadline, day > planner.calendar.startOfDay(for: due) { return empty(.pastDeadline) }
            if let last = task.recurrence?.until, day > planner.calendar.startOfDay(for: last) { return empty(.pastRepeat) }
            if capacity.off { return empty(.off) }
            if capacity.ended { return empty(.ended) }
            if bounds.problem != nil { return empty(.dependency) }
            let intervals = capacity.slots.compactMap { bounds.clipped($0, on: day) }
            let longest = intervals.map(\.count).max() ?? 0
            if longest < length {
                if capacity.longestOpening >= length { return empty(.dependency, longest: longest) }
                return empty(longest == 0 ? .booked : .tooShort, longest: longest)
            }
            let openings = intervals.compactMap { interval -> Opening? in
                guard interval.count >= length else { return nil }
                let starts = interval.lowerBound...(interval.upperBound - length)
                // Prefer a familiar start. Otherwise use the first quarter hour
                // that fits, falling back to the exact minute for a tight gap.
                let quarter = ((starts.lowerBound + 14) / 15) * 15
                let defaultStart = starts.contains(quarter) ? quarter : starts.lowerBound
                let suggested = current.map { min(starts.upperBound, max(starts.lowerBound, $0)) } ?? defaultStart
                return Opening(interval: interval, starts: starts, suggested: suggested)
            }
            return Day(id: day, openings: openings, longest: longest, status: .available)
        }
    }

    public func preferred(on day: Day, near minute: Int?) -> Opening? {
        guard let minute, (0..<1440).contains(minute) else { return day.openings.first }
        return day.openings.min { abs($0.suggested - minute) < abs($1.suggested - minute) }
    }
}
