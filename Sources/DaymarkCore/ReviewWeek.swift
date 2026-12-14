import Foundation

/// Completion is an instant. An open task stays on its planned civil day until
/// moved. A focus session belongs to the day the timer finished, even if the
/// linked task is unfinished, has moved, or no longer exists.
public struct ReviewDay: Identifiable, Sendable {
    public let day: Date
    public var id: Date { day }
    public let completed: [WorkItem]
    public let unfinished: [WorkItem]
    public let sessions: [FocusSession]
    public let reflection: DailyRecord?
    public let minutes: Int

    fileprivate init(_ row: DailyActivity, sessions: [FocusSession], reflection: DailyRecord?) {
        day = row.day
        completed = row.completed.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        unfinished = row.remaining.sorted(by: WorkItem.plannedOrder)
        self.sessions = sessions.sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
        self.reflection = reflection
        minutes = row.minutes
    }
}

/// An independent group for open timers keeps them out of the no-project task
/// bucket. A deleted task must not silently become an open focus session.
public enum ReviewGroup: Hashable, Sendable {
    case project(UUID), unassigned, openFocus, missingTask

    fileprivate init(_ task: WorkItem) {
        self = task.projectID.map(Self.project) ?? .unassigned
    }
}

public struct ReviewTotals: Sendable, Equatable {
    public fileprivate(set) var completed = 0
    public fileprivate(set) var unfinished = 0
    public fileprivate(set) var minutes = 0
    public fileprivate(set) var sessions = 0
    public fileprivate(set) var reflections = 0
    public fileprivate(set) var estimatedMinutes = 0

    public init(_ days: [ReviewDay]) {
        for day in days {
            completed += day.completed.count
            unfinished += day.unfinished.count
            // Match the sum returned by review days, including its daily rounding.
            minutes += day.minutes
            sessions += day.sessions.count
            if day.reflection != nil { reflections += 1 }
            estimatedMinutes += day.unfinished.reduce(0) { $0 + $1.duration }
        }
    }
}

public struct ReviewWeek: Sendable {
    public let days: [ReviewDay]
    public let totals: ReviewTotals
    public let previous: ReviewTotals
    /// All groups with activity in the current seven days, even in a filtered view.
    public let groups: [ReviewGroup: ReviewTotals]

    public init(through: Date, tasks: [WorkItem], sessions: [FocusSession], reflections: [DailyRecord],
                group: ReviewGroup? = nil, calendar: Calendar = .current) {
        let series = DailyActivity.series(through: through, days: 14, tasks: tasks, sessions: sessions, calendar: calendar)
        let validDays = Set(series.map(\.day))
        var byDay = [Date: [FocusSession]]()
        var linked = Set<UUID>()
        for session in sessions where !session.isBreak {
            guard let end = session.endedAt, end >= series[0].day else { continue }
            let key = calendar.startOfDay(for: end)
            guard validDays.contains(key) else { continue }
            byDay[key, default: []].append(session)
            if let id = session.taskID { linked.insert(id) }
        }
        var taskGroups = [UUID: ReviewGroup]()
        for task in tasks where linked.contains(task.id) { taskGroups[task.id] = ReviewGroup(task) }
        func source(_ session: FocusSession) -> ReviewGroup {
            guard let id = session.taskID else { return .openFocus }
            return taskGroups[id] ?? .missingTask
        }
        var records = [Date: DailyRecord]()
        for record in reflections where record.day >= series[0].day {
            let key = calendar.startOfDay(for: record.day)
            if validDays.contains(key), records[key] == nil { records[key] = record }
        }
        var breakdown = [ReviewGroup: ReviewTotals]()
        var rows = [ReviewDay]()
        for (index, activity) in series.enumerated() {
            var day = activity
            var work = byDay[day.day] ?? []
            if index >= 7 {
                for task in day.completed { breakdown[ReviewGroup(task), default: .init([])].completed += 1 }
                for task in day.planned where !task.isDone {
                    let key = ReviewGroup(task)
                    breakdown[key, default: .init([])].unfinished += 1
                    breakdown[key, default: .init([])].estimatedMinutes += task.duration
                }
                var seconds = [ReviewGroup: Int]()
                for session in work {
                    let key = source(session)
                    seconds[key, default: 0] += session.accumulated
                    breakdown[key, default: .init([])].sessions += 1
                }
                for (key, count) in seconds { breakdown[key, default: .init([])].minutes += count / 60 }
            }
            if let group {
                day.completed.removeAll { ReviewGroup($0) != group }
                day.planned.removeAll { ReviewGroup($0) != group }
                work.removeAll { source($0) != group }
                day.minutes = work.reduce(0) { $0 + $1.accumulated } / 60
            }
            rows.append(ReviewDay(day, sessions: work, reflection: group == nil ? records[day.day] : nil))
        }
        days = Array(rows.suffix(7))
        totals = ReviewTotals(days)
        previous = ReviewTotals(Array(rows.prefix(7)))
        groups = breakdown
    }
}
