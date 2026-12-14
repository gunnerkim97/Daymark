import Foundation

public struct DiaryStrip: Sendable {
    public struct Mark: Identifiable, Equatable, Sendable {
        public let day: Date
        public let id: String
        public let saved: Bool
        public let drafted: Bool
    }
    public let days: [Mark]

    public init(around day: Date, entries: [DiaryEntry], drafts: [DiaryDraft],
                trailing: Bool = false, calendar: Calendar = .current) {
        let dates = DiaryDay.calendar(calendar)
        let today = dates.startOfDay(for: day)
        let offset = trailing ? 6 : (dates.component(.weekday, from: today) - dates.firstWeekday + 7) % 7
        let saved = Set(entries.map(\.dayKey))
        let drafted = Set(drafts.map(\.entry.dayKey))
        days = (0..<7).compactMap { index in
            guard let d = dates.date(byAdding: .day, value: index - offset, to: today) else { return nil }
            let key = DiaryDay.key(d, calendar: dates)
            return Mark(day: d, id: key, saved: saved.contains(key), drafted: drafted.contains(key))
        }
    }
}

public struct DiaryTimeline: Sendable {
    public let dayKey: String
    public let happened: [DiaryMoment]
    public let planned: [DiaryMoment]
    public let earlier: [DiaryMoment]
    public var all: [DiaryMoment] { happened + planned + earlier }

    /// Current records are evidence of what was checked off, recorded or still
    /// planned, never proof of attendance. Previous entries only come from
    /// saved days, never drafts, and are compared using civil calendar keys.
    public init(day: Date, now: Date, tasks: [WorkItem] = [], focus: [FocusSession] = [],
                briefings: [BriefPlan] = [], reflections: [DailyRecord] = [],
                entries: [DiaryEntry] = [], projects: [Project] = [], calendar: Calendar = .current) {
        let dates = DiaryDay.calendar(calendar)
        let start = dates.startOfDay(for: day)
        let end = dates.date(byAdding: .day, value: 1, to: start) ?? start
        let key = DiaryDay.key(day, calendar: dates)
        let today = DiaryDay.key(now, calendar: dates)
        dayKey = key
        func onDay(_ date: Date?) -> Bool { date.map { $0 >= start && $0 < end } ?? false }
        let finished = tasks.filter { $0.isDone && onDay($0.completedAt) && ($0.completedAt ?? .distantFuture) <= now }
        let open = tasks.filter { !$0.isDone && onDay($0.day) }
        let sessions = focus.filter { !$0.isBreak && onDay($0.endedAt) && ($0.endedAt ?? .distantFuture) <= now }
        func timeOrder(_ left: DiaryMoment, _ right: DiaryMoment) -> Bool {
            if left.time != right.time { return (left.time ?? "~") < (right.time ?? "~") }
            return left.id < right.id
        }
        var actual = finished.compactMap { DiaryMoment(task: $0, calendar: dates) }
        actual += sessions.compactMap { DiaryMoment(session: $0, calendar: dates) }
        var scheduled = open.compactMap { DiaryMoment(task: $0, calendar: dates) }.sorted(by: timeOrder)
        if let plan = briefings.first(where: { $0.dayKey == key }), let item = DiaryMoment(plan: plan) {
            scheduled.insert(item, at: 0)
        }
        if key <= today, let row = reflections.first(where: { onDay($0.day) }) {
            if let moment = DiaryMoment(reflection: row, next: false, calendar: dates) { actual.append(moment) }
            if let moment = DiaryMoment(reflection: row, next: true, calendar: dates) { scheduled.append(moment) }
        }
        happened = actual.sorted(by: timeOrder)
        planned = scheduled

        var previous = [DiaryMoment]()
        func remember(_ moment: DiaryMoment?, _ reason: String) {
            guard var item = moment, !previous.contains(where: { $0.id == item.id }) else { return }
            item.reason = reason
            previous.append(item)
        }

        let history = entries.filter { $0.dayKey < key && $0.dayKey <= today }
        let sameDate = history.filter { $0.dayKey.suffix(5) == key.suffix(5) }
            .max(by: { $0.dayKey < $1.dayKey })
        if let sameDate { remember(DiaryMoment(entry: sameDate), "On this day") }
        if let last = dates.date(byAdding: .day, value: -7, to: start) {
            let lastKey = DiaryDay.key(last, calendar: dates)
            if let entry = history.first(where: { $0.dayKey == lastKey }) {
                remember(DiaryMoment(entry: entry), "One week earlier")
            }
        }
        if let entry = history.max(by: { $0.dayKey < $1.dayKey }) {
            remember(DiaryMoment(entry: entry), "Previous entry")
        }

        let relevant = Set(finished.map(\.id) + open.map(\.id))
        let previousSession = focus.filter {
            !$0.isBreak && $0.accumulated > 0 && ($0.endedAt ?? .distantFuture) < start &&
            ($0.endedAt ?? .distantFuture) <= now && $0.taskID.map(relevant.contains) == true
        }.max { ($0.endedAt ?? .distantPast) < ($1.endedAt ?? .distantPast) }
        if let previousSession {
            remember(DiaryMoment(session: previousSession, calendar: dates), "Same task")
        }

        // Shared-project evidence requires a real, surviving project and
        // matching IDs. A recurring title alone cannot connect two entries.
        let touched = Set((finished + open).compactMap(\.projectID))
        let available = Set(projects.filter { touched.contains($0.id) }.map(\.id))
        if !available.isEmpty {
            let candidates = tasks.filter { item in
                guard let completed = item.completedAt, completed < start, completed <= now,
                      let id = item.projectID else { return false }
                return available.contains(id)
            }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            for item in candidates.prefix(2) {
                remember(DiaryMoment(task: item, calendar: dates), "Same project")
            }
        }
        if previous.isEmpty, let row = reflections.filter({ $0.day < start && $0.day <= now && !$0.win.isEmpty })
            .max(by: { $0.day < $1.day }) {
            remember(DiaryMoment(reflection: row, next: false, calendar: dates), "Previous highlight")
        }
        earlier = previous
    }
}
