import Foundation

/// Calculate each input once, regardless of the number of habits using it.
public struct HabitHistory: Sendable {
    public struct Day: Identifiable, Sendable, Equatable {
        public enum State: String, Codable, Sendable {
            case met, partial, open, missed, skipped, rest, paused, future, earlier, unavailable
        }
        public let id: Date
        public let state: State
        public let amount: Int
        public let target: Int
        /// Source identities are a projection, never stored in a habit or exported with it.
        public let recordIDs: [UUID]
        public var counted: Bool {
            switch state {
            case .met, .partial, .open, .missed: return true
            default: return false
            }
        }
        public var editable: Bool { counted || state == .skipped }
        public var fraction: Double { target > 0 ? min(1, Double(amount) / Double(target)) : 0 }
    }

    public struct Row: Identifiable, Sendable {
        public var id: UUID { item.id }
        public let item: Habit
        public let days: [Day]
        public let current: Day
        public let met: Int
        public let opportunities: Int
        public let streak: Int
        public let best: Int
        public var paused: Bool { current.state == .paused }
        public var available: Bool { current.state != .unavailable }
    }

    public let dates: [Date]
    public let rows: [Row]
    public let today: Date
    public let due: [Row]
    public var completed: Int { due.filter { $0.current.state == .met }.count }

    public init(habits: [Habit], now: Date = Date(), days: Int = 91, tasks: [WorkItem]? = [],
                sessions: [FocusSession]? = [], calendar: Calendar = .current) {
        let last = calendar.startOfDay(for: now)
        let planner = Planner(calendar: calendar)
        let dates = (0..<min(366, max(1, days))).reversed().map { planner.addingDays(-$0, to: last) }
        let first = dates.first ?? last
        self.today = last
        self.dates = dates
        var focus = [Date: Int]()
        var focusRecords = [Date: [UUID]]()
        if let sessions, habits.contains(where: { $0.measure == .focus }) {
            for value in sessions where !value.isBreak {
                guard let end = value.endedAt, end >= first, end <= now else { continue }
                let key = calendar.startOfDay(for: end)
                focusRecords[key, default: []].append(value.id)
                focus[key, default: 0] += max(0, min(86400, value.accumulated))
            }
        }
        var completions = [Date: [UUID]]()
        var tagged = [String: [Date: [UUID]]]()
        let desired = Set(habits.compactMap { $0.tag.map { LibraryIndex.key($0) } })
        if let tasks, habits.contains(where: { $0.measure == .tasks }) {
            for item in tasks {
                guard let end = item.completedAt, end >= first, end <= now else { continue }
                let key = calendar.startOfDay(for: end)
                completions[key, default: []].append(item.id)
                if !desired.isEmpty {
                    for tag in Set(item.tags.map(LibraryIndex.key)) where desired.contains(tag) {
                        tagged[tag, default: [:]][key, default: []].append(item.id)
                    }
                }
            }
        }
        rows = habits.map { item in
            let source = item.tag.map { tagged[LibraryIndex.key($0)] ?? [:] } ?? completions
            let unavailable = (item.measure == .tasks && tasks == nil) || (item.measure == .focus && sessions == nil)
            var logs = [Date: Habit.Log]()
            for log in item.logs.reversed() {
                if log.day < first { break }
                logs[log.day] = log
            }
            let values = dates.map { day -> Day in
                guard let goal = item.goal(on: day) else { return Day(id: day, state: .earlier, amount: 0, target: 0, recordIDs: []) }
                func result(_ state: Day.State, _ amount: Int = 0, _ ids: [UUID] = []) -> Day {
                    Day(id: day, state: state, amount: amount, target: goal.target, recordIDs: ids)
                }
                if goal.paused { return result(.paused) }
                if unavailable { return result(.unavailable) }
                guard item.scheduled(on: day, calendar: calendar) else { return result(.rest) }
                let entry = logs[day]
                guard entry?.skipped != true else { return result(.skipped) }
                let amount: Int
                let ids: [UUID]
                switch item.measure {
                case .manual:
                    ids = []
                    amount = entry?.amount ?? 0
                case .tasks:
                    ids = source[day] ?? []
                    amount = ids.count
                case .focus:
                    ids = focusRecords[day] ?? []
                    amount = (focus[day] ?? 0) / 60
                }
                if amount >= goal.target { return result(.met, amount, ids) }
                if amount > 0 { return result(.partial, amount, ids) }
                return result(day == last ? .open : .missed, 0, ids)
            }
            var streak = 0, best = 0, met = 0, opportunities = 0
            for day in values where day.counted {
                opportunities += 1
                if day.state == .met {
                    met += 1
                    streak += 1
                    best = max(best, streak)
                } else if day.id < last { streak = 0 }
            }
            return Row(item: item, days: values, current: values[values.count - 1], met: met,
                       opportunities: opportunities, streak: streak, best: best)
        }.sorted { lhs, rhs in
            if lhs.paused != rhs.paused { return !lhs.paused }
            let order = lhs.item.title.localizedStandardCompare(rhs.item.title)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
        due = rows.filter { $0.current.counted }
    }
}
