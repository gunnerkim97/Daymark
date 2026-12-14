import Foundation

/// One explicit choice from a small set. Only the task and its proposed
/// appointment are stored by Apply. Suggestions and availability are transient.
public struct TaskFit: Equatable, Sendable, Identifiable {
    public enum Reason: String, Sendable, Codable {
        case due, unlocks, planned, priority, dueNext, clearsSlot, available
    }

    public var id: UUID { change.id }
    public let change: PlannerChange
    public let reason: Reason
    public let unlocks: Int
    public let opening: Opening
    public var spareMinutes: Int { opening.minutes - change.after.duration }
    public var task: WorkItem { change.before }

    public struct Opening: Equatable, Sendable, Identifiable, Codable {
        /// The end stays stable when the minute changes in a current opening.
        public var id: Int { end }
        public let start: Int
        public let end: Int
        public var minutes: Int { end - start }
    }

    public struct Report: Sendable {
        public let day: Date
        public let openings: [Opening]
        public let selected: Opening?
        public let suggestions: [TaskFit]
        public let total: Int
        public let waiting: Int
        public let tooLong: Int
        public let missedDeadlines: Int
        public let off: Bool
        public let ended: Bool
    }

    public struct Options: Equatable, Sendable {
        public var request: PlannerRequest
        public var maximum: Int?
        public var projectID: UUID?
        public var endingAt: Int?
        public var shortestFirst: Bool
        public init(request: PlannerRequest, maximum: Int? = nil, projectID: UUID? = nil,
                    endingAt: Int? = nil, shortestFirst: Bool = false) {
            self.request = request
            self.maximum = maximum
            self.projectID = projectID
            self.endingAt = endingAt
            self.shortestFirst = shortestFirst
        }
        public var valid: Bool {
            request.valid && request.days == 1 && (1...1440).contains(maximum ?? 1440)
                && (1...1440).contains(endingAt ?? 1440)
        }
    }

    private struct Candidate {
        let task: WorkItem
        let unlocks: Int
        let priority: Int
        let reason: Reason
        let lastFinish: Int

        func fits(_ opening: Opening) -> Bool {
            opening.start + task.duration <= min(lastFinish, opening.end)
        }
    }

    /// Select future, unreserved minutes only. Unlike a full schedule, this
    /// answers "what could I do?" so each dependency must actually be finished.
    public static func preview(tasks: [WorkItem], projects: [Project], options: Options,
                               planner: Planner = Planner(), limit: Int = 8) throws -> Report {
        guard options.valid else { throw DaymarkError("Choose one day and a valid length of time.") }
        let request = options.request
        let archived = Set(projects.lazy.filter(\.archived).map(\.id))
        if let id = options.projectID, !projects.contains(where: { $0.id == id && !$0.archived }) {
            throw DaymarkError("This project is no longer available. Choose another project.")
        }
        guard let capacity = planner.capacities(tasks: tasks, request: request).first else {
            throw DaymarkError("Review the working hours for this day.")
        }
        let day = capacity.date
        let nextDay = planner.addingDays(1, to: day)
        let slots = capacity.slots.map { slot in
            Opening(start: slot.lowerBound, end: slot.upperBound)
        }
        let graph = tasks.contains(where: { !$0.waitsFor.isEmpty }) ? TaskDependencies(tasks) : nil
        var waiting = 0, missed = 0
        var candidates = [Candidate]()
        var roomNeeded = Int.max
        for item in tasks {
            guard !item.isDone, item.progress != .hold, item.minute == nil, (1...1440).contains(item.duration),
                  (item.day == day || (item.day == nil && request.includeBacklog)),
                  !request.excluded.contains(item.id),
                  options.projectID == nil || item.projectID == options.projectID,
                  item.projectID.map({ !archived.contains($0) }) ?? true else { continue }
            if let due = item.deadline, due < day { missed += 1; continue }
            if graph?.blocked(item) == true { waiting += 1; continue }
            var unlocks = 0, latest = 1440
            if let graph {
                for following in graph.unlocks(item.id) where !following.isDone {
                    if let dayOfTask = following.day, let minute = following.minute {
                        if dayOfTask < day { latest = 0 }
                        if dayOfTask == day { latest = min(latest, minute) }
                    }
                    if following.waitsFor.allSatisfy({ $0 == item.id || graph.items[$0]?.isDone == true }) {
                        unlocks += 1
                    }
                }
            }
            let reason: Reason
            let priority: Int
            if item.deadline == day { reason = .due; priority = 0 }
            else if unlocks > 0 { reason = .unlocks; priority = 1 }
            else if item.day == day { reason = .planned; priority = 2 }
            else if item.priority >= 2 { reason = .priority; priority = 3 }
            else if item.deadline == nextDay { reason = .dueNext; priority = 4 }
            else { reason = .available; priority = 5 }
            candidates.append(Candidate(task: item, unlocks: unlocks, priority: priority, reason: reason, lastFinish: latest))
            if item.duration <= (options.maximum ?? 1440) { roomNeeded = min(roomNeeded, item.duration) }
        }

        let selected: Opening?
        if let wanted = options.endingAt {
            selected = slots.first { $0.id == wanted }
        } else {
            // A short gap at the start of a day should not hide a usable one.
            // Work with the smallest viable duration, even for thousands of tasks.
            selected = slots.first { slot in
                slot.minutes >= roomNeeded && candidates.contains {
                    $0.task.duration <= (options.maximum ?? 1440) && $0.fits(slot)
                }
            } ?? slots.first
        }
        let qualified = candidates.filter { candidate in
            guard let selected, candidate.task.duration <= (options.maximum ?? 1440) else { return false }
            return candidate.fits(selected)
        }.sorted { lhs, rhs in
            let a = lhs.task, b = rhs.task
            if options.shortestFirst && a.duration != b.duration { return a.duration < b.duration }
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            if a.priority != b.priority { return a.priority > b.priority }
            if lhs.unlocks != rhs.unlocks { return lhs.unlocks > rhs.unlocks }
            if a.deadline != b.deadline { return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture) }
            if a.duration != b.duration { return a.duration > b.duration }
            return Planner.order(a, b)
        }

        var choices = [TaskFit]()
        if let selected {
            for candidate in qualified.prefix(max(0, min(limit, 100))) {
                let change = PlannerChange(candidate.task, day: day, minute: selected.start)
                let perfect = candidate.task.duration == selected.minutes && candidate.reason == .available
                choices.append(TaskFit(change: change, reason: perfect ? .clearsSlot : candidate.reason,
                                       unlocks: candidate.unlocks, opening: selected))
            }
        }
        return Report(day: day, openings: slots, selected: selected, suggestions: choices, total: qualified.count,
                      waiting: waiting, tooLong: candidates.count - qualified.count,
                      missedDeadlines: missed, off: capacity.off, ended: capacity.ended)
    }

    /// Never silently substitute a different task, time, or availability window.
    public func reserve(options: Options, in db: Database, calendarBlocks: [WorkItem] = [],
                        planner: Planner = Planner(), now: Date = Date()) throws {
        try db.transaction {
            guard try WorkHours.active(in: db) == options.request.profile,
                  calendarBlocks.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
                throw DaymarkError("Availability changed. Check the opening again.")
            }
            var fresh = options
            fresh.request.now = now
            let tasks = try db.all(WorkItem.self) + calendarBlocks
            let current = try Self.preview(tasks: tasks, projects: db.all(Project.self), options: fresh, planner: planner, limit: 100)
            guard let match = current.suggestions.first(where: { $0.id == self.id }),
                  match.opening == opening,
                  try Database.encoder().encode(match.change) == Database.encoder().encode(change) else {
                throw DaymarkError("This suggestion has changed. Choose an updated time or task.")
            }
            try planner.checkOpening(change, tasks: tasks, request: fresh.request, now: now)
            try planner.apply([change], to: db)
        }
    }
}
