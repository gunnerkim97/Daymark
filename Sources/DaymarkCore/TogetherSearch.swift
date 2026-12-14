import Foundation

/// Unstored, sanitized desktop inputs. With selected calendars, a missing day
/// means the calendar has not been checked. nil coverage means Daymark only.
public struct TogetherContext: Sendable, Equatable {
    public let covered: Set<Date>?
    let busy: [WorkItem]
    public let start: Int
    public let end: Int
    public let gap: Int

    public init(covered: Set<Date>? = nil, busy: [WorkItem] = [], start: Int = 540, end: Int = 1020, gap: Int = 0) {
        self.covered = covered
        self.busy = busy.map { item in
            var block = WorkItem(title: "Busy")
            block.id = item.id
            block.day = item.day
            block.createdAt = item.createdAt
            block.minute = item.minute
            block.duration = item.duration
            return block
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        self.start = start
        self.end = end
        self.gap = gap
    }

    public func checked(_ date: Date) -> Bool { covered?.contains(date) ?? true }
}

/// One local snapshot can serve several boards. No Calendar or task text is
/// retained in the saved plan.
public struct TogetherSchedule: Sendable {
    public let planner: Planner
    public let now: Date
    public let hours: WorkHours?
    public let context: TogetherContext
    public let checkWork: Bool
    let tasks: [WorkItem]
    private let archived, active, booked: Set<UUID>

    public init(now: Date, planner: Planner = Planner(), checkWork: Bool = true, tasks: [WorkItem] = [],
                projects: [Project] = [], sessions: [FocusSession] = [], dispatch: [DispatchPlan] = [],
                hours: WorkHours? = nil, context: TogetherContext = .init()) {
        self.now = now
        self.planner = planner
        self.checkWork = checkWork
        self.tasks = checkWork ? tasks : []
        self.hours = checkWork && hours?.enabled == true && hours?.issue == nil ? hours : nil
        self.context = checkWork ? context : .init()
        archived = Set(projects.lazy.filter(\.archived).map(\.id))
        active = Set(sessions.lazy.filter(\.active).compactMap(\.taskID))
        booked = Set(dispatch.flatMap { $0.booking?.blocks.map(\.id) ?? [] })
    }

    fileprivate func work(_ item: WorkItem, protected: Set<UUID>) -> TogetherWork {
        if CalendarBusySpan.isBlock(item.id) { return .init(item, lock: .calendar) }
        if !MemoryScreen.allowed(item.tags) || !MemoryScreen.allowed(item.title) { return .init(item, lock: .hidden) }
        let reason: TogetherWork.Lock?
        if active.contains(item.id) { reason = .focus }
        else if booked.contains(item.id) { reason = .booked }
        else if item.progress == .hold { reason = .hold }
        else if item.projectID.map(archived.contains) == true { reason = .archived }
        else if item.repetition != .never || item.part != nil || item.nextID != nil { reason = .series }
        else if !(1...1440).contains(item.duration) { reason = .invalid }
        else if let day = item.day, let minute = item.minute {
            if let time = planner.date(on: day, minute: minute) { reason = time <= now ? .started : nil }
            else { reason = .invalid }
        } else { reason = nil }
        return .init(item, lock: reason ?? (protected.contains(item.id) ? .manual : nil))
    }
}

public struct TogetherWork: Sendable, Identifiable, Equatable {
    public enum Lock: String, Sendable {
        case calendar = "Calendar busy"
        case hidden = "Private"
        case focus = "Active Focus"
        case booked = "Booked route"
        case hold = "On hold"
        case archived = "Archived"
        case series = "Series or part"
        case invalid = "Check time"
        case started = "Already started"
        case manual = "Protected"
    }
    public let id: UUID
    public let title: String
    public let day: Date?
    public let minute: Int?
    public let duration: Int
    public let deadline: Date?
    public let lock: Lock?
    public var canOpen: Bool { lock != .calendar && lock != .hidden }

    fileprivate init(_ item: WorkItem, lock: Lock?) {
        id = item.id
        title = lock == .calendar ? "Busy" : lock == .hidden ? "Private task" : item.title
        day = item.day
        minute = item.minute
        duration = min(1440, max(1, item.duration))
        deadline = item.deadline
        self.lock = lock
    }
}

public struct TogetherDay: Sendable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let marks: [TogetherMark]
    public let work: [TogetherWork]
    public let due: [TogetherWork]
    public let checked: Bool
}

public struct TogetherLeave: Sendable, Identifiable {
    public let person: TogetherPerson
    public var id: UUID { person.id }
    public let cost, busy, unknown: Int
    public var over: Int { max(0, cost - person.allowance) }
    public var fits: Bool { over + unknown + busy == 0 }
}

public struct TogetherOption: Sendable, Identifiable {
    public var id: Date { start }
    public let start, last: Date
    public let leave: [TogetherLeave]
    public let work: [TogetherWork]
    public let due: [TogetherWork]
    public let expired: Bool
    public let checked: Bool
    public var blocked: Int { work.lazy.filter { $0.lock != nil }.count }
    public var busy: Int { leave.reduce(0) { $0 + $1.busy } }
    public var unknown: Int { leave.reduce(0) { $0 + $1.unknown } }
    public var over: Int { leave.reduce(0) { $0 + $1.over } }
    /// Whole tasks must move even when only part of an overnight block overlaps.
    public var minutes: Int { work.reduce(0) { $0 + ($1.lock == .calendar ? 0 : $1.duration) } }
    public var cost: Int { leave.reduce(0) { $0 + $1.cost } }
    public var unresolvedDue: [TogetherWork] {
        let displaced = Set(work.map(\.id))
        return due.filter { !displaced.contains($0.id) && ($0.day ?? .distantFuture) >= start }
    }

    public enum State: String, Sendable {
        case past = "Past"
        case fixed = "Busy"
        case over = "Over budget"
        case unknown = "Unknown"
        case unchecked = "Unchecked"
        case review = "Review"
        case clear = "Clear"
    }
    public var state: State {
        if expired { return .past }
        if busy > 0 || blocked > 0 { return .fixed }
        if over > 0 { return .over }
        if unknown > 0 { return .unknown }
        if !checked { return .unchecked }
        if !work.isEmpty || !due.isEmpty { return .review }
        return .clear
    }

    fileprivate init(_ span: ArraySlice<TogetherDay>, plan: TogetherPlan, today: Date) {
        start = span[span.startIndex].date
        last = span[span.endIndex - 1].date
        expired = start < today
        checked = span.allSatisfy(\.checked)
        leave = plan.people.enumerated().map { index, person in
            let values = span.map { $0.marks[index] }
            return TogetherLeave(person: person, cost: values.filter { $0 == .work }.count,
                                 busy: values.filter { $0 == .busy }.count, unknown: values.filter { $0 == .unknown }.count)
        }
        var seen = Set<UUID>()
        work = span.flatMap(\.work).filter { seen.insert($0.id).inserted }
        due = span.flatMap(\.due)
    }
}

public struct TogetherBoard: Sendable {
    public let plan: TogetherPlan
    public let days: [TogetherDay]
    public let options: [TogetherOption]
    public let schedule: TogetherSchedule
    let dependencies: TaskDependencies
    let nearby: [WorkItem]

    public init?(plan: TogetherPlan, schedule: TogetherSchedule) {
        let planner = schedule.planner, calendar = planner.calendar
        guard plan.issue(calendar: calendar) == nil else { return nil }
        self.plan = plan
        self.schedule = schedule
        let raws = planner.days(starting: plan.first, count: plan.count, tasks: schedule.tasks + schedule.context.busy)
        let days = raws.map { day -> TogetherDay in
            let work = (day.blocks.map(\.item).filter { !$0.isDone } + day.flexible)
                .map { schedule.work($0, protected: plan.protectedIDs) }
            let due = day.due.map { schedule.work($0, protected: plan.protectedIDs) }
            let marks = plan.people.map { plan.mark(for: $0, on: day.date, hours: schedule.hours, calendar: calendar) }
            return .init(date: day.date, marks: marks, work: work, due: due,
                         checked: schedule.checkWork && schedule.context.checked(day.date))
        }
        self.days = days
        // Several starts can be reviewed together. Index dependencies once.
        // Keep the preceding overnight day and both gap margins for capacity.
        if days.contains(where: { !$0.work.isEmpty }) {
            let earliest = planner.addingDays(-TogetherMoves.reach - 2, to: plan.first)
            let end = planner.addingDays(plan.count + TogetherMoves.reach + 1, to: plan.first)
            nearby = schedule.tasks.filter { item in
                guard let day = item.day else { return false }
                return day >= earliest && day < end
            }
            dependencies = TaskDependencies(schedule.tasks)
        } else {
            nearby = []
            dependencies = TaskDependencies([])
        }
        let today = calendar.startOfDay(for: schedule.now)
        options = (0...(plan.count - plan.length)).map {
            TogetherOption(days[$0..<($0 + plan.length)], plan: plan, today: today)
        }
    }

    public var next: TogetherOption? {
        // Prefer the first span that is already clear or has a complete
        // move preview. An unresolved review stays available as a fallback.
        for candidate in options where !candidate.expired {
            switch candidate.state {
            case .clear: return candidate
            case .review:
                if candidate.work.isEmpty, candidate.unresolvedDue.isEmpty { return candidate }
                if preview(start: candidate.start).canReview { return candidate }
            default: break
            }
        }
        return options.first { $0.state == .review } ?? options.first { $0.state == .unchecked }
            ?? options.first { !$0.expired } ?? options.first
    }
    public func option(_ start: Date) -> TogetherOption? { options.first { $0.start == start } }
    public var pins: [TogetherOption] { plan.pins.compactMap { option($0.start) } }
}
