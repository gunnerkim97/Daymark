import Foundation

/// Match two real visits on a Planner clock. Generate each feasible minute
/// only once, then compare actual instants so an elapsed wait remains right
/// on a 23-hour or 25-hour day.
struct ReturnSearch {
    typealias Slot = ReturnPair.Slot
    typealias Origin = ReturnWindow.Visit.Origin
    let tasks: [WorkItem]
    let projects: [Project]
    let windows: [ReturnWindow]
    let sessions: [FocusSession]
    let dispatch: [DispatchPlan]
    let hours: WorkHours?
    let planner: Planner
    let context: PlannerAvailability
    let now: Date

    private var changed: DaymarkError {
        DaymarkError("A task or reservation changed. Open the latest pair and check the times again.")
    }

    func find(_ request: ReturnRequest) throws -> ReturnOptions {
        let day = planner.calendar.startOfDay(for: request.day)
        let span = request.nextDay ? 2 : 1
        let prior = request.replacing
        let plan = PlannerRequest(day: day, now: now, days: span, start: context.start,
                                  end: context.end, gap: context.gap, workHours: hours)
        guard plan.valid, (0..<1440).contains(request.earliest),
              (1...1440).contains(request.processMinutes), (0...1440).contains(request.graceMinutes) else {
            throw DaymarkError("Check working hours and the earliest start. Wait 1 to 1,440 minutes and allow up to one day to return.")
        }
        guard request.launch.id != request.check.id else { throw DaymarkError("Choose two different tasks.") }
        if let prior {
            guard case .existing = request.launch, case .existing = request.check,
                  windows.first(where: { $0.id == prior.id }) == prior,
                  prior.taskIDs == [request.launch.id, request.check.id],
                  prior.zone == planner.calendar.timeZone.identifier else { throw changed }
        }
        let ids: Set<UUID> = [request.launch.id, request.check.id]
        guard !windows.contains(where: { $0.id != prior?.id && !ids.isDisjoint(with: $0.taskIDs) }) else {
            throw DaymarkError("A task belongs to another return window. Choose a different task or release that window first.")
        }
        guard !dispatch.contains(where: { $0.booking?.blocks.contains { ids.contains($0.id) } == true }) else {
            throw DaymarkError("A task is reserved by Dispatch. Choose a different task or release that trip first.")
        }
        guard !sessions.contains(where: { $0.active && $0.taskID.map(ids.contains) == true }) else {
            throw DaymarkError("Finish the active or paused Focus session on these tasks first.")
        }
        let working = prior.map { $0.launch.start <= now || $0.actualReady != nil } ?? false
        let first = try item(request.launch, allowDone: working)
        let last = try item(request.check, allowDone: false)
        let firstOrigin = try origin(first, choice: request.launch, replacing: prior?.launch)
        let lastOrigin = try origin(last, choice: request.check, replacing: prior?.check)
        if working, let prior {
            guard planner.calendar.isDate(prior.launch.start, inSameDayAs: day),
                  prior.launch.matches(first, planner: planner),
                  request.processMinutes == prior.processMinutes, request.graceMinutes == prior.graceMinutes else {
                throw DaymarkError("The first visit has started. Keep its timing and return rule, or remove this link and review both tasks.")
            }
        }
        guard context.busy.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
            throw DaymarkError("Refresh Calendar before reviewing these visits.")
        }
        let padding = context.gap > 0 ? 1 : 0
        for offset in (-padding)..<(span + padding) where !context.checked(planner.addingDays(offset, to: day)) {
            throw DaymarkError("Calendar availability is incomplete. Wait for the selected calendars to refresh.")
        }
        let other = tasks.filter { !ids.contains($0.id) }
        let free = planner.capacities(tasks: other + context.busy, request: plan)
        // During a replan, use fresh dates for both sides of a dependency.
        // Neither task's old minute constrains the other one.
        let cleared = [first, last].map { item -> WorkItem in
            var clean = item
            clean.minute = nil
            return clean
        }
        let graph = TaskDependencies(other + cleared)
        guard !graph.downstream(of: last.id).contains(first.id) else {
            throw DaymarkError("The start task depends on the return task. Swap the visits or check their prerequisites.")
        }
        let launches: [Slot]
        if working, let prior {
            launches = [.init(start: prior.launch.start, duration: prior.launch.duration)]
        } else {
            let bounds = graph.window(for: first, planner: planner, now: now)
            if let problem = bounds.problem { throw DaymarkError(problem) }
            launches = slots(for: first, origin: firstOrigin, days: Array(free.prefix(1)), earliest: request.earliest,
                             bounds: bounds)
        }
        // A direct dependency on setup is checked by the elapsed comparisons
        // below. Preserve every other prerequisite and downstream deadline.
        var check = last
        if check.waitsFor.contains(first.id) {
            if working, let prior, prior.launch.end <= now, !first.isDone {
                throw DaymarkError("Mark the first task complete before moving a return that depends on it.")
            }
            check.waitsFor.removeAll { $0 == first.id }
        }
        let bounds = graph.window(for: check, planner: planner, now: now)
        if let problem = bounds.problem { throw DaymarkError(problem) }
        let checks = slots(for: last, origin: lastOrigin, days: free, earliest: 0, bounds: bounds)
        var rows = [ReturnOptions.Row]()
        for launch in launches {
            let ready = prior?.actualReady ?? launch.end.addingTimeInterval(TimeInterval(request.processMinutes * 60))
            let latest = ready.addingTimeInterval(TimeInterval(request.graceMinutes * 60))
            let after = max(ready, launch.end.addingTimeInterval(TimeInterval(plan.gap * 60)))
            let civilMinimum = planner.minute(of: launch.start) + launch.duration + plan.gap
            var pairs = [ReturnPair](), late: ReturnPair?
            for visit in checks where visit.start >= after {
                // Preserve Planner's civil buffer as well as elapsed minutes.
                let sameDay = planner.calendar.isDate(launch.start, inSameDayAs: visit.start)
                let clock = planner.minute(of: visit.start) + (sameDay ? 0 : 1440)
                guard clock >= civilMinimum else { continue }
                let option = ReturnPair(launch: launch, check: visit, ready: ready, latest: latest)
                if option.isLate {
                    if pairs.isEmpty { late = option }
                    break
                }
                pairs.append(option)
            }
            rows.append(.init(launch: launch, ready: ready, latest: latest, pairs: pairs, late: late))
        }
        return .init(request: request, rows: rows, inProgress: working,
                     launchOrigin: firstOrigin, checkOrigin: lastOrigin)
    }

    private func item(_ selection: ReturnRequest.Choice, allowDone: Bool) throws -> WorkItem {
        guard !CalendarBusySpan.isBlock(selection.id) else { throw DaymarkError("Choose a task from Tasks. Calendar events are read-only.") }
        let stored = tasks.first { $0.id == selection.id }
        switch selection {
        case .create(let id, _, let minutes):
            guard stored == nil, (1...1440).contains(minutes), !selection.title.isEmpty, selection.title.count <= 240,
                  !selection.title.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw DaymarkError("Give each new visit a short title and allow 1 to 1,440 minutes.")
            }
            var task = WorkItem(title: selection.title)
            task.id = id
            task.duration = minutes
            task.createdAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
            return task
        case .existing(let item):
            guard stored == item else { throw changed }
            guard allowDone || !item.isDone, item.progress != .hold, item.repetition == .never,
                  item.part == nil, item.nextID == nil, (1...1440).contains(item.duration) else {
                throw DaymarkError("Choose an open task with no hold, repeat rule or split parts.")
            }
            if let project = item.projectID, !projects.contains(where: { $0.id == project && !$0.archived }) {
                throw DaymarkError("Choose a task from an active project.")
            }
            return item
        }
    }

    private func origin(_ task: WorkItem, choice: ReturnRequest.Choice, replacing previous: ReturnWindow.Visit?) throws -> Origin {
        if case .create = choice { return .created }
        if let previous {
            guard previous.id == task.id else { throw changed }
            if let saved = task.day, let minute = task.minute,
               planner.date(on: saved, minute: minute) == previous.start {
                return previous.origin
            }
            // An explicit change in Planner supersedes a previous assignment.
            // Never silently reinstate or release the original time.
        }
        if task.minute != nil { return .fixed }
        return task.day == nil ? .inbox : .dated
    }

    /// WorkItem duration uses civil clock minutes. A hands-on visit cannot
    /// silently gain or lose an hour. The unbooked gap may cross either DST
    /// boundary. Midnight belongs to the day the visit started.
    private func slots(for task: WorkItem, origin: Origin, days: [WorkHoursCapacity],
                       earliest: Int, bounds: DependencyWindow) -> [Slot] {
        var all = [Slot]()
        for day in days {
            if (origin == .dated || origin == .fixed) && !task.belongs(to: day.date, calendar: planner.calendar) { continue }
            if let due = task.deadline, planner.calendar.startOfDay(for: due) < day.date { continue }
            let next = planner.addingDays(1, to: day.date)
            for free in day.slots {
                guard let range = bounds.clipped(free, on: day.date) else { continue }
                let first = max(earliest, range.lowerBound)
                let chosen = origin == .fixed ? task.minute : nil
                var minute = chosen ?? ((first + 14) / 15 * 15)
                while minute >= first && minute <= range.upperBound - task.duration {
                    let last = minute + task.duration
                    let end = last == 1440 ? next : planner.date(on: day.date, minute: last)
                    if let start = planner.date(on: day.date, minute: minute), let end, start >= now,
                       end.timeIntervalSince(start) == TimeInterval(task.duration * 60) {
                        all.append(.init(start: start, duration: task.duration))
                    }
                    if chosen != nil { break }
                    minute += 15
                }
            }
        }
        return all
    }
}
