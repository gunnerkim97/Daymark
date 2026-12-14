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
    /// Optional fields preserve sessions created before the break timer and handoff notes.
    private var rest: Bool?
    public private(set) var cue: String?
    /// Absent on timers, including records written by earlier versions.
    private var entered: Bool?
    public var isManual: Bool { entered == true }
    public var isBreak: Bool { rest == true }
    public static let cueLimit = 500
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
    init(breakMinutes: Int, now: Date) {
        taskID = nil
        title = "Break"
        startedAt = now
        resumedAt = now
        targetSeconds = breakMinutes * 60
        rest = true
    }

    /// Manual records always represent a closed, continuous block. Never
    /// promote one into a running timer or replace a timer's measured clock.
    init(logged task: WorkItem, minutes: Int, endedAt end: Date, correcting previous: FocusSession?) {
        taskID = task.id
        title = previous?.title ?? task.title
        targetSeconds = minutes * 60
        accumulated = targetSeconds
        startedAt = end.addingTimeInterval(-TimeInterval(targetSeconds))
        endedAt = end
        entered = true
        if let previous {
            id = previous.id
            cue = previous.cue
        }
    }

    var validDetails: Bool {
        if isManual {
            guard let end = endedAt, !isBreak, resumedAt == nil, taskID != nil,
                  accumulated == targetSeconds, targetSeconds.isMultiple(of: 60),
                  end.timeIntervalSince(startedAt) == TimeInterval(accumulated) else { return false }
        }
        if isBreak { return active && taskID == nil && cue == nil && targetSeconds <= 3600 }
        guard let cue else { return true }
        return cue.count <= Self.cueLimit && cue.utf8.count <= 8_192 && !cue.contains("\0")
    }
    mutating func setCue(_ text: String) throws {
        guard !isBreak else { throw DaymarkError("Choose a focus session to leave a note.") }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count <= Self.cueLimit, clean.utf8.count <= 8_192, !clean.contains("\0") else {
            throw DaymarkError("Shorten the note to 500 characters or fewer and remove any null characters.")
        }
        cue = clean.isEmpty ? nil : clean
    }
    /// A note edited elsewhere must not interfere with pausing or ending the timer.
    func sameClock(as session: FocusSession) -> Bool {
        var copy = self
        copy.cue = session.cue
        return copy == session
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
        endedAt = max(startedAt, min(now, predictedEnd ?? now))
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
        for session in sessions where !session.isBreak {
            if let i = bucket(session.endedAt) { seconds[i] += session.accumulated }
        }
        for index in rows.indices { rows[index].minutes = seconds[index] / 60 }
        return rows
    }
}
