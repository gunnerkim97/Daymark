import Foundation

/// Derive both the visual trace and each evidence list from one ordered
/// series. A hidden or missing source cannot silently become a zero.
public struct GoalProgress: Identifiable, Sendable {
    public enum State: String, CaseIterable, Sendable {
        case achieved, ended, ahead, behind, upcoming, unavailable
        public var title: String {
            switch self {
            case .achieved: return "Reached"
            case .ended: return "Period ended"
            case .ahead: return "On pace"
            case .behind: return "Below pace"
            case .upcoming: return "Upcoming"
            case .unavailable: return "Missing source"
            }
        }
    }
    public struct Event: Identifiable, Sendable {
        public let id: UUID
        public let day: Date
        public let amount: Int
        /// Focus events store their seconds, rounded only after summation.
        public let habitDay: Date?
    }
    public struct Reading: Identifiable, Sendable {
        public var id: UUID { target.id }
        public let target: OutcomeGoal.Target
        public let issue: String?
        public let events: [Event]
        public let values: [Int]
        public var current: Int { values.last ?? target.baseline }
        public var fraction: Double { target.fraction(at: current) }
        public var remaining: Int { target.remaining(at: current) }
        public var reached: Bool { issue == nil && remaining == 0 }

        public func pace(daysLeft: Int) -> (amount: Int, days: Int)? {
            guard issue == nil, remaining != 0, daysLeft > 0 else { return nil }
            let interval = min(7, daysLeft)
            return (Int(ceil(Double(remaining) * Double(interval) / Double(daysLeft))), interval)
        }
    }
    public struct Sample: Identifiable, Sendable {
        public let id: Date
        public let fraction: Double
    }
    public var id: UUID { goal.id }
    public let goal: OutcomeGoal
    public let readings: [Reading]
    public let series: [Sample]
    public let state: State
    public let daysLeft: Int
    public let period: Int
    public let today: Date
    public let pace: Double
    public let ratio: Double?
    public var reached: Int { readings.filter(\.reached).count }
    public var outlook: OutcomeGoal.CheckIn.Outlook? {
        goal.checkIns.last(where: { $0.day <= today && $0.outlook != nil })?.outlook
    }

    public init(_ goal: OutcomeGoal, now: Date = Date(), tasks: [WorkItem]? = [], sessions: [FocusSession]? = [],
                projects: [Project]? = [], habits: [Habit]? = [], calendar: Calendar = .current) {
        self.goal = goal
        let today = calendar.startOfDay(for: now)
        self.today = today
        let planner = Planner(calendar: calendar)
        let start = calendar.startOfDay(for: goal.start)
        let lastDay = calendar.startOfDay(for: goal.end)
        let end = planner.addingDays(1, to: lastDay)
        let length = max(1, min(OutcomeGoal.maximumDays, calendar.dateComponents([.day], from: start, to: end).day ?? 1))
        period = length
        let elapsed = min(length, max(0, calendar.dateComponents([.day], from: start, to: today).day ?? 0))
        daysLeft = length - elapsed
        let expected = Double(elapsed) / Double(length)
        pace = expected
        let dates: [Date] = today < start ? [] : (0..<min(elapsed + 1, length)).map { planner.addingDays($0, to: start) }
        let needsProjects = goal.targets.contains { $0.source == .focus && $0.projectID != nil }
        let work = needsProjects ? Dictionary(uniqueKeysWithValues: (tasks ?? []).map { ($0.id, $0.projectID) }) : [:]
        let inputs = goal.targets.map { target -> Reading in
            let source = target.source
            var events = [Event]()
            var issue: String?
            func add(_ moment: Date?, id: UUID, amount: Int) {
                guard let moment, moment >= start, moment < end, moment <= now else { return }
                events.append(Event(id: id, day: calendar.startOfDay(for: moment), amount: amount, habitDay: nil))
            }
            if let project = target.projectID, projects?.contains(where: { $0.id == project }) != true {
                issue = projects == nil ? "Turn on Projects" : "Project unavailable"
            } else {
                switch source {
                case .value:
                    for entry in goal.checkIns {
                        if let reading = entry.readings.first(where: { $0.targetID == target.id }) {
                            add(entry.day, id: entry.id, amount: reading.amount)
                        }
                    }
                case .tasks:
                    if let tasks {
                        let tag = target.tag.map(LibraryIndex.key)
                        for task in tasks where task.completedAt != nil {
                            if let id = target.projectID, id != task.projectID { continue }
                            if let tag, !task.tags.contains(where: { LibraryIndex.key($0) == tag }) { continue }
                            add(task.completedAt, id: task.id, amount: 1)
                        }
                    } else { issue = "Turn on Tasks" }
                case .focus:
                    if target.projectID != nil, tasks == nil {
                        issue = "Turn on Tasks"
                    } else if let sessions {
                        for item in sessions where !item.isBreak {
                            if let project = target.projectID {
                                guard let task = item.taskID, let assigned = work[task], assigned == project else { continue }
                            }
                            add(item.endedAt, id: item.id, amount: min(86400, max(0, item.accumulated)))
                        }
                    } else { issue = "Turn on Focus" }
                case .habit:
                    if let habit = habits?.first(where: { $0.id == target.habitID }) {
                        if habit.measure == .tasks && tasks == nil { issue = "Turn on Tasks" }
                        else if habit.measure == .focus && sessions == nil { issue = "Turn on Focus" }
                        else if !dates.isEmpty {
                            let stop = min(now, end.addingTimeInterval(-0.001))
                            let history = HabitHistory(habits: [habit], now: stop, days: dates.count,
                                                       tasks: tasks, sessions: sessions, calendar: calendar)
                            for day in history.rows[0].days where day.state == .met {
                                let key = BriefPlan(day: day.id, calendar: calendar).id
                                events.append(Event(id: key, day: day.id, amount: 1, habitDay: day.id))
                            }
                        }
                    } else { issue = habits == nil ? "Turn on Habits" : "Habit unavailable" }
                }
            }
            // Stable order preserves the most recent manual check-in on a date.
            events.sort { $0.day < $1.day }
            var index = 0, total = target.baseline
            let values = dates.map { date -> Int in
                while index < events.count && events[index].day <= date {
                    if source == .value { total = events[index].amount }
                    else { total += events[index].amount }
                    index += 1
                }
                return source == .focus ? total / 60 : total
            }
            return Reading(target: target, issue: issue, events: events, values: values)
        }
        readings = inputs
        guard !inputs.isEmpty, inputs.allSatisfy({ $0.issue == nil }) else {
            ratio = nil
            series = []
            state = .unavailable
            return
        }
        let samples = dates.enumerated().map { index, date in
            Sample(id: date, fraction: inputs.reduce(0.0) { $0 + $1.target.fraction(at: $1.values[index]) } / Double(inputs.count))
        }
        series = samples
        let progress = samples.last?.fraction ?? 0
        ratio = progress
        if today < start { state = .upcoming }
        else if inputs.allSatisfy(\.reached) { state = .achieved }
        else if today > lastDay { state = .ended }
        else { state = progress >= expected ? .ahead : .behind }
    }
}
