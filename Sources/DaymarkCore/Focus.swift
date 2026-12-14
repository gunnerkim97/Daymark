import Foundation

public struct FocusSession: Record {
    public static let kind = "focus"
    public var id = UUID()
    public let taskID: UUID?
    public let title: String
    public let startedAt: Date
    public let targetSeconds: Int
    public private(set) var resumedAt: Date?
    public private(set) var accumulated = 0
    public private(set) var endedAt: Date?
    public var active: Bool { endedAt == nil }
    public var paused: Bool { active && resumedAt == nil }
    public var predictedEnd: Date? { resumedAt?.addingTimeInterval(TimeInterval(targetSeconds - accumulated)) }

    public init(task: WorkItem? = nil, minutes: Int, now: Date = Date()) {
        self.taskID = task?.id
        self.title = task?.title ?? "Open focus"
        self.startedAt = now
        self.resumedAt = now
        self.targetSeconds = max(1, min(480, minutes)) * 60
    }
    public func elapsed(at now: Date = Date()) -> Int {
        let running = resumedAt.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0
        return min(targetSeconds, accumulated + running)
    }
    public func remaining(at now: Date = Date()) -> Int { targetSeconds - elapsed(at: now) }
    public mutating func pause(at now: Date = Date()) {
        guard active, !paused else { return }
        if remaining(at: now) <= 0 { finish(at: now); return }
        accumulated = elapsed(at: now)
        resumedAt = nil
    }
    public mutating func resume(at now: Date = Date()) {
        if paused { resumedAt = now }
    }
    public mutating func finish(at now: Date = Date()) {
        guard active else { return }
        endedAt = min(now, predictedEnd ?? now)
        accumulated = elapsed(at: now)
        resumedAt = nil
    }
}

public struct DailyRecord: Record {
    public static let kind = "reflection"
    public var id = UUID()
    @RequiredCivilDay public var day: Date
    public var win = ""
    public var next = ""
    public init(day: Date) { self.day = Calendar.current.startOfDay(for: day) }
}

public struct DailyActivity: Identifiable, Sendable {
    public let day: Date
    public var id: Date { day }
    public var completed: [WorkItem] = []
    public var minutes = 0
    public var planned: [WorkItem] = []
    public var remaining: [WorkItem] { planned.filter { !$0.isDone } }

    public static func series(through date: Date, days: Int = 7, tasks: [WorkItem], sessions: [FocusSession], calendar: Calendar = .current) -> [DailyActivity] {
        let count = max(1, min(366, days))
        let end = calendar.startOfDay(for: date)
        var rows = (0..<count).map { DailyActivity(day: calendar.date(byAdding: .day, value: $0 + 1 - count, to: end) ?? end) }
        let dates = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.day, $0) })
        let first = rows[0].day
        let exclusive = calendar.date(byAdding: .day, value: 1, to: end) ?? .distantFuture
        func bucket(_ date: Date?) -> Int? {
            guard let date, first <= date, date < exclusive else { return nil }
            return dates[date] ?? dates[calendar.startOfDay(for: date)]
        }
        for task in tasks {
            if let i = bucket(task.day) { rows[i].planned.append(task) }
            if let i = bucket(task.completedAt) { rows[i].completed.append(task) }
        }
        var seconds = [Int](repeating: 0, count: count)
        for session in sessions {
            if let i = bucket(session.endedAt) { seconds[i] += session.accumulated }
        }
        for index in rows.indices { rows[index].minutes = seconds[index] / 60 }
        return rows
    }
}
