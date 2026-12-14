import Foundation

/// A running order is an authored local date and wall times. Starting a run
/// freezes the schedule to instants so a timezone change cannot move a deadline.
public struct ShowCue: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var speaker: String
    public var direction: String
    public var seconds: Int
    public var minimum: Int
    /// Minutes from the plan's civil day, including the following day.
    public var fixedMinute: Int?

    public init(_ title: String, seconds: Int = 300, minimum: Int? = nil, fixedMinute: Int? = nil,
                speaker: String = "", direction: String = "") {
        id = UUID()
        self.title = title
        self.speaker = speaker
        self.direction = direction
        self.seconds = seconds
        self.minimum = minimum ?? seconds
        self.fixedMinute = fixedMinute
    }

    public static let maximumSeconds = 12 * 3600
    func validate(_ number: Int) throws {
        guard ShowPlan.valid(title), ShowPlan.valid(speaker, length: 120, optional: true),
              ShowPlan.valid(direction, length: 640, optional: true) else {
            throw DaymarkError("Check cue \(number). Use a title up to 160 characters, a speaker up to 120 and a single line of notes up to 640.")
        }
        guard (1...Self.maximumSeconds).contains(seconds), minimum > 0, minimum <= seconds else {
            throw DaymarkError("Check cue \(number). Choose 1 second to 12 hours and a positive minimum within that duration.")
        }
    }
}

public struct ShowPlan: Codable, Equatable, Sendable {
    public static let maximumCues = 200
    public var title: String
    @RequiredCivilDay public var day: Date
    public var minute: Int
    public var finishMinute: Int?
    public var cues: [ShowCue]

    public init(title: String, day: Date, minute: Int, finishMinute: Int? = nil, cues: [ShowCue]) {
        self.title = title
        self.day = Calendar.current.startOfDay(for: day)
        self.minute = minute
        self.finishMinute = finishMinute
        self.cues = cues
    }

    static func valid(_ text: String, length: Int = 160, optional: Bool = false) -> Bool {
        text.count <= length && text.utf8.count <= length * 8 &&
            (optional || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
            !text.contains(where: { $0.isNewline || $0 == "\0" || $0 == "\t" })
    }

    public func validate() throws {
        guard Self.valid(title), (0..<1440).contains(minute),
              Calendar(identifier: .gregorian).component(.era, from: day) == 1,
              (1...9998).contains(Calendar(identifier: .gregorian).component(.year, from: day)) else {
            throw DaymarkError("Give this order a title up to 160 characters and a valid start time.")
        }
        guard (1...Self.maximumCues).contains(cues.count), Set(cues.map(\.id)).count == cues.count else {
            throw DaymarkError("Include 1 to \(Self.maximumCues) distinct cues.")
        }
        var last = minute
        for (index, cue) in cues.enumerated() {
            try cue.validate(index + 1)
            if let fixed = cue.fixedMinute {
                guard (0..<2880).contains(fixed), fixed > last || (index == 0 && fixed == last) else {
                    throw DaymarkError("Check the fixed start for cue \(index + 1). Fixed times must move forward from the start. Choose next day after midnight.")
                }
                last = fixed
            }
        }
        if let finishMinute, finishMinute <= last || finishMinute > 2879 {
            throw DaymarkError("Choose a finish after the start and every fixed cue, within this day or the next.")
        }
    }

    /// Resolve a local time strictly. Do not turn 02:30 into 03:30 on a skipped hour.
    private func instant(_ value: Int, calendar: Calendar) throws -> Date {
        guard let target = calendar.date(byAdding: .day, value: value / 1440, to: day),
              let result = calendar.date(bySettingHour: value % 1440 / 60, minute: value % 60,
                                         second: 0, of: target, matchingPolicy: .strict, repeatedTimePolicy: .first),
              calendar.isDate(result, inSameDayAs: target) else {
            throw DaymarkError("A planned time falls in a skipped hour in this time zone. Edit the time to continue.")
        }
        return result
    }

    /// A rehearsal can be previewed without claiming the live operator slot.
    public func starting(rehearsal: Bool, at now: Date) throws -> ShowSchedule {
        var plan = try schedule()
        let start = ShowLive.instant(now)
        if rehearsal {
            let offset = start.timeIntervalSince(plan.start)
            plan.start = start
            plan.finish = plan.finish?.addingTimeInterval(offset)
            for i in plan.rows.indices {
                let fixed = plan.rows[i].fixedAt
                plan.rows[i].fixedAt = fixed?.addingTimeInterval(offset)
            }
        }
        plan.rows[0].started = start
        return plan
    }

    public func schedule(calendar: Calendar = .current) throws -> ShowSchedule {
        try validate()
        let start = try instant(minute, calendar: calendar)
        let finish = try finishMinute.map { try instant($0, calendar: calendar) }
        let rows = try cues.map { cue in
            ShowBeat(cue: cue, fixedAt: try cue.fixedMinute.map { try instant($0, calendar: calendar) },
                     target: cue.seconds)
        }
        return ShowSchedule(title: title, start: start, finish: finish, rows: rows)
    }
}

/// A performance owns a snapshot of each cue. Editing a later plan cannot
/// change the meaning of a recorded duration, cut or speaker assignment.
public struct ShowBeat: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID { cue.id }
    public let cue: ShowCue
    public internal(set) var fixedAt: Date?
    public internal(set) var target: Int
    public internal(set) var started: Date?
    public internal(set) var ended: Date?
    public internal(set) var held: Int = 0

    public var actual: Int? {
        guard let started, let ended else { return nil }
        return Int(ended.timeIntervalSince(started))
    }
}

public struct ShowSchedule: Codable, Equatable, Sendable {
    public let title: String
    public internal(set) var start: Date
    public internal(set) var finish: Date?
    public internal(set) var rows: [ShowBeat]

    public var planned: Int { rows.reduce(0) { $0 + $1.cue.seconds } }
    public var flexible: Int { rows.reduce(0) { $0 + $1.cue.seconds - $1.cue.minimum } }
}

public struct ShowRun: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let rehearsal: Bool
    public internal(set) var schedule: ShowSchedule
    public var first: Date { schedule.rows.first?.started ?? schedule.start }
    public var last: Date? { schedule.rows.last(where: { $0.started != nil })?.ended }
    public var completed: Bool { schedule.rows.last?.ended != nil }
    public var performed: Int { schedule.rows.filter { $0.ended != nil }.count }

    init(order: ShowOrder, rehearsal: Bool, at now: Date) throws {
        id = UUID()
        self.rehearsal = rehearsal
        schedule = try order.plan.starting(rehearsal: rehearsal, at: now)
    }

    func validateHistory() throws {
        let failure = DaymarkError("Check the recorded cue times and protected lengths in this run.")
        let rows = schedule.rows
        guard ShowPlan.valid(schedule.title), (1...ShowPlan.maximumCues).contains(rows.count),
              Set(rows.map(\.id)).count == rows.count, rows.first?.started != nil else { throw failure }
        var previous = schedule.start
        var expected = rows.first?.started
        for (index, beat) in rows.enumerated() {
            try beat.cue.validate(index + 1)
            guard beat.target >= beat.cue.minimum, beat.target <= beat.cue.seconds,
                  beat.started == nil || beat.started == expected, beat.held >= 0 else { throw failure }
            if let fixed = beat.fixedAt {
                guard let minute = beat.cue.fixedMinute, (0..<2880).contains(minute),
                      fixed > previous || (index == 0 && fixed == previous) else { throw failure }
                previous = fixed
            } else if beat.cue.fixedMinute != nil { throw failure }
            if beat.started != nil {
                guard let actual = beat.actual, actual >= beat.held else { throw failure }
            } else if beat.ended != nil || beat.held != 0 { throw failure }
            expected = beat.ended
        }
        if let finish = schedule.finish, finish <= previous { throw failure }
    }
}

public struct ShowOrder: Record {
    public static let kind = "showOrder"
    public let id: UUID
    public var plan: ShowPlan
    /// Tool-created proposals need an explicit review in the app before starting.
    public var needsReview: Bool
    public internal(set) var history: [ShowRun] = []

    public init(plan: ShowPlan, needsReview: Bool = false) {
        id = UUID()
        self.plan = plan
        self.needsReview = needsReview
    }

    public func validate() throws {
        try plan.validate()
        guard Set(history.map(\.id)).count == history.count else {
            throw DaymarkError("Two performances in this order have the same ID.")
        }
        for run in history { try run.validateHistory() }
    }

    /// One order for the dashboard and for plain page entry. Prefer the live
    /// show, then the nearest approved future plan, then recent work.
    public static func preferred(in orders: [Self], live: ShowLive?, now: Date) -> Self? {
        if let live, let active = orders.first(where: { $0.id == live.orderID }) { return active }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let upcoming = orders.filter { !$0.needsReview && ($0.plan.day > today ||
            ($0.plan.day == today && $0.plan.minute >= minute)) }
        return upcoming.min { ($0.plan.day, $0.plan.minute) < ($1.plan.day, $1.plan.minute) } ?? orders.first
    }

    /// Apply just the operator's chosen durations by stable cue ID. A fully
    /// protected cue stays fully protected. Never lower a partial minimum
    /// beyond what is needed for a shorter duration.
    public func adopting(_ ids: Set<UUID>, from run: ShowRun, includeHolds: Bool) throws -> Self {
        guard history.contains(run), !ids.isEmpty else { throw DaymarkError("Choose recorded durations from this order.") }
        var next = self
        for id in ids {
            guard let beat = run.schedule.rows.first(where: { $0.id == id }), let actual = beat.actual,
                  let index = plan.cues.firstIndex(where: { $0.id == id }) else {
                throw DaymarkError("A selected cue has changed. Review these durations again.")
            }
            let length = actual - (includeHolds ? 0 : beat.held)
            let cue = plan.cues[index]
            next.plan.cues[index].seconds = length
            next.plan.cues[index].minimum = cue.seconds == cue.minimum ? length : min(cue.minimum, length)
        }
        try next.plan.validate()
        return next
    }
}
