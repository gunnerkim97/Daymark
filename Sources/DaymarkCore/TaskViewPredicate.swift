import Foundation

/// Compile relative dates and tag sets once per query. Comparing date ranges
/// here avoids extracting calendar components from every task in a large list.
struct TaskViewPredicate {
    let rule: TaskViewRule
    let today: Date
    let tomorrow: Date
    private let plan: DateWindow
    private let due: DateWindow
    private let terms: Set<String>
    private let query: String
    private let phrase: Bool

    private let completed: Set<UUID>?
    init(_ rule: TaskViewRule, tasks: [WorkItem], tags: [String], now: Date, calendar: Calendar) {
        self.rule = rule
        if rule.state == .waiting || rule.state == .ready {
            completed = Set(tasks.lazy.filter(\.isDone).map(\.id))
        } else { completed = nil }
        // A midnight offset transition can make a day start at 01:00.
        // Adding one day to that instant would include the first hour of
        // tomorrow, which is why the actual local day boundary matters.
        let day = calendar.dateInterval(of: .day, for: now)
        let start = day?.start ?? calendar.startOfDay(for: now)
        let following = day?.end ?? .distantFuture
        today = start
        tomorrow = following
        plan = DateWindow(rule.planned, start, following, calendar)
        due = DateWindow(rule.due, start, following, calendar)
        terms = Set(tags.map { $0.lowercased() })
        let query = rule.text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = query
        phrase = query.contains(where: \.isWhitespace)
    }

    func matches(_ task: WorkItem) -> Bool {
        if rule.state == .done && !task.isDone || rule.state == .open && task.isDone { return false }
        if let stage = TaskProgress(rawValue: rule.state.rawValue), task.isDone || task.progress != stage { return false }
        if rule.state == .repeating && !task.isOpenRepeat { return false }
        if let completed {
            guard !task.isDone else { return false }
            let waiting = task.waitsFor.contains { !completed.contains($0) }
            if waiting != (rule.state == .waiting) { return false }
        }
        if rule.unassigned && task.projectID != nil { return false }
        if let id = rule.projectID, id != task.projectID { return false }
        if task.priority < rule.minPriority { return false }
        if let limit = rule.maxMinutes, task.duration > limit { return false }
        if !plan.matches(task.day) || !due.matches(task.deadline) { return false }
        if rule.overdue {
            let missed = (task.day ?? .distantFuture) < today || (task.deadline ?? .distantFuture) < today
            guard !task.isDone && missed else { return false }
        }
        if rule.todayList {
            let range = today..<tomorrow
            let planned = task.day.map(range.contains) == true
            let deadline = !task.isDone && task.deadline.map(range.contains) == true
            if !planned && !deadline { return false }
        }
        if !terms.isEmpty {
            switch rule.tagMode {
            case .any:
                if !task.tags.contains(where: { terms.contains($0.lowercased()) }) { return false }
            case .exclude:
                if task.tags.contains(where: { terms.contains($0.lowercased()) }) { return false }
            case .all:
                guard task.tags.count >= terms.count, terms.isSubset(of: task.tags.map { $0.lowercased() }) else { return false }
            }
        }
        guard !query.isEmpty else { return true }
        if phrase {
            let fields = [task.title, task.notes] + task.tags + task.steps.map(\.title)
            return fields.joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
        return task.title.localizedCaseInsensitiveContains(query) || task.notes.localizedCaseInsensitiveContains(query)
            || task.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) })
            || task.steps.contains(where: { $0.title.localizedCaseInsensitiveContains(query) })
    }
}

private enum DateWindow {
    case any, missing, present, before(Date), from(Date), range(Date, Date), invalid

    init(_ filter: TaskViewDate, _ today: Date, _ tomorrow: Date, _ calendar: Calendar) {
        switch filter {
        case .any: self = .any
        case .unset: self = .missing
        case .set: self = .present
        case .past: self = .before(today)
        case .future: self = .from(tomorrow)
        case .today: self = .range(today, tomorrow)
        case .tomorrow:
            guard let day = calendar.dateInterval(of: .day, for: tomorrow) else { self = .invalid; return }
            self = .range(tomorrow, day.end)
        case .nextSeven:
            guard let end = calendar.date(byAdding: .day, value: 7, to: today) else { self = .invalid; return }
            self = .range(today, calendar.startOfDay(for: end))
        case .thisWeek, .nextWeek:
            guard let week = calendar.dateInterval(of: .weekOfYear, for: today) else { self = .invalid; return }
            if filter == .thisWeek { self = .range(week.start, week.end) }
            else if let next = calendar.dateInterval(of: .weekOfYear, for: week.end) { self = .range(next.start, next.end) }
            else { self = .invalid }
        }
    }

    func matches(_ date: Date?) -> Bool {
        switch self {
        case .any: return true
        case .missing: return date == nil
        case .present: return date != nil
        case .before(let bound): return date.map { $0 < bound } ?? false
        case .from(let bound): return date.map { $0 >= bound } ?? false
        case .range(let start, let end): return date.map { start <= $0 && $0 < end } ?? false
        case .invalid: return false
        }
    }
}
