import Foundation
import CryptoKit

/// These are live questions for the person planning the day. Acknowledgment
/// belongs only to this briefing, and only to this version of the source.
public struct BriefAlert: Identifiable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable, CaseIterable {
        case blocked, overdue, overlap, due, waiting, milestone, decisionReview, agentFailure, routineFailure
        public var title: String {
            switch self {
            case .blocked: return "Agent needs you"
            case .overdue: return "Past deadline"
            case .overlap: return "Overlapping blocks"
            case .due: return "Due today"
            case .waiting: return "Waiting on tasks"
            case .decisionReview: return "Review decision"
            case .milestone: return "Milestone"
            case .agentFailure: return "Agent failed"
            case .routineFailure: return "Check routine"
            }
        }
        fileprivate var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }
    public let reason: Reason
    public let source: UUID
    public let title: String
    public let detail: String
    public let date: Date?
    public let id: String

    fileprivate init(_ reason: Reason, source: UUID, title: String, detail: String = "",
                     date: Date? = nil, version: String = "") {
        self.source = source
        self.reason = reason
        self.title = title
        self.detail = detail
        self.date = date
        // Neither titles nor summaries are duplicated into the daily record.
        let marker = reason.rawValue + source.uuidString + version
        self.id = Data(SHA256.hash(data: Data(marker.utf8))).base64EncodedString()
    }
}

public struct BriefSnapshot: Sendable {
    public let plan: BriefPlan
    public let date: Date
    public let pending: [BriefAlert]
    public let reviewed: [BriefAlert]
    public let scheduled: [WorkItem]
    public let priorities: [WorkItem]
    public let missing: Int
    public let suggestions: [WorkItem]
    public let isToday: Bool
    public var minutes: Int { priorities.reduce(0) { $0 + ($1.isDone ? 0 : $1.duration) } }
    public var completed: Int { priorities.filter(\.isDone).count }

    public init(day: Date, plan: BriefPlan?, tasks: [WorkItem], projects: [Project],
                agents: [AgentRun], routines: [Routine], calendarBlocks: [WorkItem] = [],
                now: Date = Date(), calendar: Calendar = .current, dependencies: TaskDependencies? = nil,
                decisions: DecisionIndex? = nil) {
        let empty = BriefPlan(day: day, calendar: calendar)
        let plan = plan.flatMap { $0.id == empty.id ? $0 : nil } ?? empty
        self.plan = plan
        let start = calendar.startOfDay(for: day)
        self.date = start
        let today = calendar.isDate(now, inSameDayAs: day)
        self.isToday = today
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let graph = dependencies ?? TaskDependencies(tasks)
        let chosen = Set(plan.taskIDs)
        self.priorities = plan.taskIDs.compactMap { graph.items[$0] }
        self.missing = plan.taskIDs.count - priorities.count
        let agenda = Planner(calendar: calendar).day(start, tasks: tasks + calendarBlocks)
        let overlaps = Set(agenda.blocks.lazy.filter { $0.hasConflict }.map(\.id))
        var queue: [BriefAlert] = []
        var placed: [WorkItem] = []
        var options: [WorkItem] = []
        for task in tasks where !task.isDone {
            let planned = task.day.map { start <= $0 && $0 < end } ?? false
            let due = task.deadline.map { $0 < end } ?? false
            let waiting = graph.blocked(task)
            if planned { placed.append(task) }
            if (planned || due || task.day == nil), !waiting, task.progress != .hold, !chosen.contains(task.id) { options.append(task) }
            // Show each task once. A deadline takes precedence over the block.
            if due, let date = task.deadline {
                let key = AgentUsageReport.dayKey(date, calendar: calendar)
                queue.append(BriefAlert(date < start ? .overdue : .due, source: task.id, title: task.title,
                                        detail: waiting ? "Waiting on prerequisites" : "", date: date,
                                        version: key + String(waiting)))
            } else if overlaps.contains(task.id) {
                let fingerprint = "\(task.minute ?? -1)+\(task.duration)"
                queue.append(BriefAlert(.overlap, source: task.id, title: task.title, date: task.start, version: fingerprint))
            } else if waiting && (planned || chosen.contains(task.id)) {
                let links = graph.waitingOn(task)
                let label = links.count == 1 ? "1 prerequisite" : "\(links.count) prerequisites"
                queue.append(BriefAlert(.waiting, source: task.id, title: task.title, detail: label,
                                        version: links.map(\.uuidString).joined()))
            }
        }
        for project in projects where !project.archived {
            for mark in project.milestones ?? [] where !mark.isDone && mark.day < end {
                let key = AgentUsageReport.dayKey(mark.day, calendar: calendar)
                queue.append(BriefAlert(.milestone, source: project.id, title: mark.title, detail: project.name,
                                        date: mark.day, version: mark.id.uuidString + key))
            }
        }
        if let decisions {
            for note in decisions.latest where decisions.due(note, now: start, calendar: calendar) {
                guard let record = note.decision, let date = record.reviewOn else { continue }
                let key = AgentUsageReport.dayKey(date, calendar: calendar)
                queue.append(BriefAlert(.decisionReview, source: note.id, title: note.title, detail: record.topic,
                                        date: date, version: key))
            }
        }
        if today {
            let cutoff = calendar.date(byAdding: .day, value: -1, to: start) ?? start
            for run in agents where run.status == .blocked || (run.status == .failed && run.updatedAt >= cutoff) {
                queue.append(BriefAlert(run.status == .blocked ? .blocked : .agentFailure, source: run.id,
                                        title: run.title, detail: run.teamMemberName ?? run.agent, date: run.updatedAt,
                                        version: "\(run.sequence)-\(run.updatedAt.timeIntervalSince1970)"))
            }
            for job in routines where job.enabled && job.status.needsAttention {
                queue.append(BriefAlert(.routineFailure, source: job.id, title: job.title, detail: job.action.title,
                                        date: job.lastRun, version: job.latestRunID?.uuidString ?? ""))
            }
        }
        queue.sort {
            if $0.reason != $1.reason { return $0.reason.rank < $1.reason.rank }
            if $0.date != $1.date { return ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            return $0.id < $1.id
        }
        let read = Set(plan.reviewed)
        pending = queue.filter { !read.contains($0.id) }
        reviewed = queue.filter { read.contains($0.id) }
        scheduled = placed.sorted(by: WorkItem.plannedOrder)
        // Prioritize deadlines first, followed by existing plans and then inbox tasks.
        func rank(_ item: WorkItem) -> Int {
            if let due = item.deadline, due < end { return 0 }
            return item.day == nil ? 2 : 1
        }
        suggestions = Array(options.sorted {
            let a = rank($0), b = rank($1)
            if a != b { return a < b }
            if a == 0, $0.deadline != $1.deadline { return ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            if $0.minute != $1.minute { return ($0.minute ?? 1440) < ($1.minute ?? 1440) }
            return $0.id.uuidString < $1.id.uuidString
        }.prefix(6))
    }
}
