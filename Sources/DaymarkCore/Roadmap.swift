import Foundation

/// A civil day on one project's timeline. Checkmarks use the completion
/// instant in the viewer's time zone, even if the original plan was different.
public struct RoadmapDay: Sendable, Identifiable {
    public let id: Date
    public fileprivate(set) var planned: [WorkItem] = []
    public fileprivate(set) var completed: [WorkItem] = []
    public fileprivate(set) var deadlines: [WorkItem] = []
    public fileprivate(set) var milestones: [RoadmapMilestone] = []
    public var minutes: Int { planned.reduce(0) { $0 + $1.duration } }
    public var isEmpty: Bool { planned.isEmpty && completed.isEmpty && deadlines.isEmpty && milestones.isEmpty }
}

public enum RoadmapIssue: String, Codable, Sendable {
    case milestonePassed, taskUnavailable, taskAfterMilestone, taskUnscheduled
    case deadlinePassed, planAfterDeadline, plannedDayPassed, deadlineUnscheduled
}

public enum RoadmapEntry: Identifiable, Sendable {
    case milestone(RoadmapMilestone)
    case deadline(WorkItem)
    case task(WorkItem)

    public var id: String {
        switch self {
        case .milestone(let item): return "milestone-\(item.id)"
        case .deadline(let task): return "deadline-\(task.id)"
        case .task(let task): return "task-\(task.id)"
        }
    }
    public var date: Date? {
        switch self {
        case .milestone(let item): return item.day
        case .deadline(let task): return task.deadline
        case .task(let task): return task.completedAt ?? task.day
        }
    }
    public var title: String {
        switch self {
        case .milestone(let item): return item.title
        case .deadline(let task), .task(let task): return task.title
        }
    }
    public static func byDate(_ lhs: RoadmapEntry, _ rhs: RoadmapEntry) -> Bool {
        let a = lhs.date ?? .distantFuture, b = rhs.date ?? .distantFuture
        if a != b { return a < b }
        if case .milestone = lhs {
            if case .deadline = rhs { return true }
        }
        if case .deadline = lhs {
            if case .milestone = rhs { return false }
        }
        return lhs.id < rhs.id
    }
}

public struct RoadmapProject: Identifiable, Sendable {
    public let project: Project
    public var id: UUID { project.id }
    public let tasks: [WorkItem]
    /// Open tasks with a planned day, including missed days.
    public let scheduled: [WorkItem]
    public let unscheduled: [WorkItem]
    public let completed: [WorkItem]
    /// Same definition as Tasks, including both deadline and planned-day misses.
    public let overdue: [WorkItem]
    /// Open tasks only, earliest deadline first.
    public let deadlines: [WorkItem]
    public let milestones: [RoadmapMilestone]
    public let focusMinutes: Int
    public let remainingMinutes: Int
    public let unscheduledMinutes: Int
    public let today: Date
    fileprivate let calendar: Calendar
    private let taskIndex: [UUID: WorkItem]
    private var days: [Date: RoadmapDay] = [:]

    /// Open deadlines and milestones, including those already due.
    public var keyDates: [RoadmapEntry] {
        (milestones.filter { !$0.isDone }.map(RoadmapEntry.milestone) +
         deadlines.map(RoadmapEntry.deadline)).sorted(by: RoadmapEntry.byDate)
    }

    /// A task with multiple problems appears only once. Its warning can be
    /// inspected separately from any issue on a milestone that links to it.
    public var attention: [RoadmapEntry] {
        let checkpoints = milestones.filter { issue(for: $0) != nil }.map(RoadmapEntry.milestone)
        let work: [RoadmapEntry] = tasks.compactMap {
            guard let issue = issue(for: $0) else { return nil }
            return issue == .plannedDayPassed ? .task($0) : .deadline($0)
        }
        return (checkpoints + work).sorted(by: RoadmapEntry.byDate)
    }

    public func task(for milestone: RoadmapMilestone) -> WorkItem? {
        milestone.taskID.flatMap { taskIndex[$0] }
    }

    public func issue(for task: WorkItem) -> RoadmapIssue? {
        guard !task.isDone else { return nil }
        let day = task.day.map(calendar.startOfDay(for:))
        if let due = task.deadline.map(calendar.startOfDay(for:)) {
            if due < today { return .deadlinePassed }
            guard let day else { return .deadlineUnscheduled }
            if day > due { return .planAfterDeadline }
        }
        if let day, day < today { return .plannedDayPassed }
        return nil
    }

    public func issue(for milestone: RoadmapMilestone) -> RoadmapIssue? {
        guard !milestone.isDone else { return nil }
        let target = calendar.startOfDay(for: milestone.day)
        if milestone.taskID != nil {
            guard let task = task(for: milestone) else { return .taskUnavailable }
            if target < today { return .milestonePassed }
            guard !task.isDone else { return nil }
            guard let plan = task.day else { return .taskUnscheduled }
            if calendar.startOfDay(for: plan) > target { return .taskAfterMilestone }
        }
        return target < today ? .milestonePassed : nil
    }

    public func day(_ date: Date) -> RoadmapDay {
        let key = calendar.startOfDay(for: date)
        return days[key] ?? RoadmapDay(id: key)
    }

    fileprivate init(project: Project, items: [WorkItem], focus: [UUID: Int], now: Date, calendar: Calendar) {
        self.project = project
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        taskIndex = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        tasks = items.sorted(by: WorkItem.plannedOrder)
        let open = tasks.filter { !$0.isDone }
        scheduled = open.filter { $0.day != nil }
        unscheduled = open.filter { $0.day == nil }
        completed = tasks.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        overdue = open.filter { $0.isOverdue(asOf: now, calendar: calendar) }
        deadlines = open.filter { $0.deadline != nil }.sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }
        milestones = (project.milestones ?? []).sorted { $0.day < $1.day }
        focusMinutes = items.reduce(0) { $0 + focus[$1.id, default: 0] } / 60
        remainingMinutes = open.reduce(0) { $0 + $1.duration }
        unscheduledMinutes = unscheduled.reduce(0) { $0 + $1.duration }

        for item in scheduled {
            guard let day = item.day.map(calendar.startOfDay(for:)) else { continue }
            days[day, default: RoadmapDay(id: day)].planned.append(item)
        }
        for item in completed {
            guard let day = item.completedAt.map(calendar.startOfDay(for:)) else { continue }
            days[day, default: RoadmapDay(id: day)].completed.append(item)
        }
        for item in deadlines {
            guard let day = item.deadline.map(calendar.startOfDay(for:)) else { continue }
            days[day, default: RoadmapDay(id: day)].deadlines.append(item)
        }
        for milestone in milestones {
            let day = calendar.startOfDay(for: milestone.day)
            days[day, default: RoadmapDay(id: day)].milestones.append(milestone)
        }
    }
}

public struct RoadmapIndex: Sendable {
    /// Active projects in the supplied order. Untagged tasks have no project lane.
    public let projects: [RoadmapProject]

    public init(projects: [Project], tasks: [WorkItem], sessions: [FocusSession] = [],
                now: Date = Date(), calendar: Calendar = .current) {
        var work: [UUID: [WorkItem]] = [:]
        for task in tasks {
            if let id = task.projectID { work[id, default: []].append(task) }
        }
        var seconds: [UUID: Int] = [:]
        for session in sessions where !session.active {
            if let id = session.taskID { seconds[id, default: 0] += session.accumulated }
        }
        self.projects = projects.filter { !$0.archived }.map {
            RoadmapProject(project: $0, items: work[$0.id] ?? [], focus: seconds, now: now, calendar: calendar)
        }
    }
}

/// Review one unscheduled task on a project day. Only the planned day will
/// change. Dates used for warnings and workload are checked again on commit.
public struct RoadmapPlan: Sendable {
    public let task: WorkItem
    public let day: Date
    public let minutesBefore: Int
    public var minutesAfter: Int { minutesBefore + task.duration }
    public let pastDeadline: Bool
    public let missedMilestones: [RoadmapMilestone]
    private let project: Project
    private let calendar: Calendar

    public init(_ task: WorkItem, on date: Date, in row: RoadmapProject) throws {
        let target = row.day(date)
        guard row.unscheduled.contains(task), target.id >= row.today else {
            throw DaymarkError("Choose an unscheduled task in this project and a day from today onward.")
        }
        self.task = task
        project = row.project
        calendar = row.calendar
        day = target.id
        minutesBefore = target.minutes
        pastDeadline = task.deadline.map { row.calendar.startOfDay(for: $0) < target.id } ?? false
        missedMilestones = row.milestones.filter {
            $0.taskID == task.id && !$0.isDone && row.calendar.startOfDay(for: $0.day) < target.id
        }
    }

    public func apply(in database: Database, now: Date = Date()) throws -> Triage.Receipt {
        try database.transaction {
            let service = Triage(database: database, calendar: calendar)
            try service.checked(project)
            let minutes = try database.all(WorkItem.self).reduce(0) { sum, item in
                guard item.projectID == project.id, !item.isDone, item.belongs(to: day, calendar: calendar) else { return sum }
                return sum + item.duration
            }
            guard minutes == minutesBefore else {
                throw DaymarkError("This day’s workload changed. Reopen the day to review the new estimate.")
            }
            return try service.decide(.schedule(day), on: task, projectID: project.id, now: now)
        }
    }
}
