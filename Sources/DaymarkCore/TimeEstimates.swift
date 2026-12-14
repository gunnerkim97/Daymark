import Foundation

/// The comparison follows completion dates. Its linked work may span multiple
/// weeks, so it must never be totaled as activity in the selected period.
public struct TimeEstimate: Sendable, Identifiable {
    public let task: WorkItem
    public let sessions: [FocusSession]
    public let recordedSeconds: Int
    public let earlierSeconds: Int
    public var id: UUID { task.id }
    public var differenceSeconds: Int? {
        recordedSeconds > 0 ? recordedSeconds - task.duration * 60 : nil
    }

    /// Round up once and never silently truncate a multi-day recording.
    public var draftMinutes: Int? {
        let minutes = (recordedSeconds + 59) / 60
        return (1...1440).contains(minutes) ? minutes : nil
    }

    fileprivate init(_ task: WorkItem, sessions: [FocusSession], since start: Date) {
        self.task = task
        self.sessions = sessions
        recordedSeconds = sessions.reduce(0) { $0 + $1.accumulated }
        earlierSeconds = sessions.reduce(0) { $0 + (($1.endedAt ?? start) < start ? $1.accumulated : 0) }
    }
}

public struct TimeEstimateTotals: Equatable, Sendable {
    public private(set) var completed = 0
    public private(set) var compared = 0
    public private(set) var estimatedSeconds = 0
    public private(set) var recordedSeconds = 0
    public private(set) var earlierSeconds = 0
    public private(set) var entries = 0
    public private(set) var manualSeconds = 0
    public private(set) var timerSeconds = 0
    public var periodSeconds: Int { manualSeconds + timerSeconds }
    public var missing: Int { completed - compared }

    fileprivate mutating func include(_ row: TimeEstimate) {
        completed += 1
        guard row.recordedSeconds > 0 else { return }
        compared += 1
        estimatedSeconds += row.task.duration * 60
        recordedSeconds += row.recordedSeconds
        earlierSeconds += row.earlierSeconds
    }

    fileprivate mutating func include(_ session: FocusSession) {
        entries += 1
        if session.isManual { manualSeconds += session.accumulated }
        else { timerSeconds += session.accumulated }
    }
}

public struct TimeEstimateReport: Sendable {
    public let start: Date
    public let through: Date
    public let compared: [TimeEstimate]
    public let missing: [TimeEstimate]
    public let entries: [FocusSession]
    public let totals: TimeEstimateTotals
    public let groups: [ReviewGroup: TimeEstimateTotals]

    /// Sessions use the same local end-day convention as ReviewWeek. Keep
    /// unfinished tasks, removed links and open focus in the period log only.
    public init(through date: Date, days: Int = 7, tasks: [WorkItem], sessions: [FocusSession],
                group: ReviewGroup? = nil, calendar: Calendar = .current) {
        let end = calendar.startOfDay(for: date)
        let first = calendar.date(byAdding: .day, value: 1 - min(366, max(1, days)), to: end) ?? end
        let start = calendar.startOfDay(for: first)
        let exclusive = calendar.dateInterval(of: .day, for: end)?.end ?? .distantFuture
        self.start = start
        through = end

        var assignment = [UUID: ReviewGroup]()
        var completed = [WorkItem]()
        for task in tasks {
            assignment[task.id] = task.projectID.map(ReviewGroup.project) ?? .unassigned
            if let date = task.completedAt, date >= start, date < exclusive { completed.append(task) }
        }
        let ids = Set(completed.map(\.id))
        var history = [UUID: [FocusSession]]()
        var groups = [ReviewGroup: TimeEstimateTotals]()
        var totals = TimeEstimateTotals()
        var log = [FocusSession]()
        for session in sessions where !session.isBreak {
            guard let date = session.endedAt, date < exclusive else { continue }
            if let id = session.taskID, ids.contains(id) { history[id, default: []].append(session) }
            guard date >= start else { continue }
            let key = session.taskID.map { assignment[$0] ?? .missingTask } ?? .openFocus
            groups[key, default: .init()].include(session)
            if group == nil || key == group {
                totals.include(session)
                log.append(session)
            }
        }

        var paired = [TimeEstimate]()
        var missing = [TimeEstimate]()
        for task in completed.sorted(by: {
            if $0.completedAt == $1.completedAt { return $0.id.uuidString < $1.id.uuidString }
            return ($0.completedAt ?? start) > ($1.completedAt ?? start)
        }) {
            let key = assignment[task.id] ?? .unassigned
            let rows = (history[task.id] ?? []).sorted(by: Self.recent)
            let row = TimeEstimate(task, sessions: rows, since: start)
            groups[key, default: .init()].include(row)
            guard group == nil || key == group else { continue }
            totals.include(row)
            if row.recordedSeconds > 0 { paired.append(row) }
            else { missing.append(row) }
        }
        self.groups = groups
        self.totals = totals
        self.missing = missing
        compared = paired
        entries = log.sorted(by: Self.recent)
    }

    private static func recent(_ lhs: FocusSession, _ rhs: FocusSession) -> Bool {
        if lhs.endedAt == rhs.endedAt { return lhs.id.uuidString < rhs.id.uuidString }
        return (lhs.endedAt ?? lhs.startedAt) > (rhs.endedAt ?? rhs.startedAt)
    }
}
