import Foundation

/// A bounded, portable view of a day. Do not pass the original task objects
/// to a renderer. Notes, links, prompts and calendar details stay behind.
public struct PaperPlan: Sendable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public let id: UUID
        public let title: String
        public let minute: Int?
        public let duration: Int
        public let completed: Bool
        public let planned: Bool
        public let due: Bool

        fileprivate init(_ task: WorkItem, day: Date, calendar: Calendar) {
            id = task.id
            title = String(task.title.prefix(500)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            planned = task.day.map { calendar.isDate($0, inSameDayAs: day) } ?? false
            due = task.deadline.map { calendar.isDate($0, inSameDayAs: day) } ?? false
            minute = planned ? task.minute.flatMap { (0..<1440).contains($0) ? $0 : nil } : nil
            duration = min(1440, max(1, task.duration))
            completed = task.isDone
        }
    }
    public struct Day: Sendable, Identifiable {
        public let id: Date
        public let intention: String
        public let priorities: [Entry]
        public let agenda: [Entry]
        public var minutes: Int { agenda.reduce(0) { $0 + ($1.planned && !$1.completed ? $1.duration : 0) } }
        public var due: Int { agenda.filter { $0.due && !$0.completed }.count }
    }
    public var days: [Day]
    public struct Options: Equatable, Sendable {
        public var intention = true
        public var priorities = true
        public var tasks = true
        public var deadlines = true
        public var completed = false
        public var hideTitles = false
        public var excluded = Set<UUID>()
        public init() {}
    }

    public init(first: Date, count: Int, tasks: [WorkItem], plans: [BriefPlan],
                options: Options = Options(), calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: first)
        let planner = Planner(calendar: calendar)
        let dates = (0..<min(7, max(1, count))).map { planner.addingDays($0, to: start) }
        let valid = Set(dates)
        let byPlan = Dictionary(plans.map { ($0.id, $0) }, uniquingKeysWith: { left, _ in left })
        var chosen = Set<UUID>()
        let intentions = dates.map { day -> BriefPlan? in
            let plan = byPlan[BriefPlan(day: day, calendar: calendar).id]
            if options.priorities, let plan { chosen.formUnion(plan.taskIDs) }
            return plan
        }
        var choices = [UUID: WorkItem]()
        var lists = [Date: [Entry]]()
        for task in tasks where !options.excluded.contains(task.id) && (options.completed || !task.isDone) {
            if chosen.contains(task.id) { choices[task.id] = task }
            let scheduled = task.day.map { calendar.startOfDay(for: $0) }
            let deadline = task.deadline.map { calendar.startOfDay(for: $0) }
            if options.tasks, let scheduled, valid.contains(scheduled) {
                lists[scheduled, default: []].append(Entry(task, day: scheduled, calendar: calendar))
            }
            if options.deadlines, let deadline, valid.contains(deadline), !options.tasks || deadline != scheduled {
                lists[deadline, default: []].append(Entry(task, day: deadline, calendar: calendar))
            }
        }
        func item(_ value: Entry) -> Entry {
            Entry(projecting: value, hideTitle: options.hideTitles, due: options.deadlines,
                  keepSchedule: options.tasks)
        }
        days = dates.enumerated().map { index, day in
            let plan = intentions[index]
            let names = (plan?.taskIDs ?? []).prefix(BriefPlan.taskLimit).compactMap { choices[$0] }
            let priorities = names.map { item(Entry($0, day: day, calendar: calendar)) }
            let entries = (lists[day] ?? []).map(item).sorted { a, b in
                if a.planned != b.planned { return a.planned }
                if a.minute != b.minute { return (a.minute ?? 1440) < (b.minute ?? 1440) }
                if a.completed != b.completed { return !a.completed }
                if a.title != b.title { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
                return a.id.uuidString < b.id.uuidString
            }
            let text = options.intention && !options.hideTitles ? plan?.intention ?? "" : ""
            return Day(id: day, intention: String(text.prefix(BriefPlan.intentionLimit)), priorities: priorities, agenda: entries)
        }
    }
}

extension PaperPlan.Entry {
    fileprivate init(projecting source: Self, hideTitle: Bool, due: Bool, keepSchedule: Bool) {
        id = source.id
        title = hideTitle ? "" : source.title
        minute = keepSchedule ? source.minute : nil
        duration = source.duration
        completed = source.completed
        planned = keepSchedule && source.planned
        self.due = due && source.due
    }
}
