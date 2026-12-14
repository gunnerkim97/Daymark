import Foundation

/// A check-in is a local calendar day. Targets and days of the week are
/// effective-dated so changing a goal today leaves yesterday's target alone.
public struct Habit: Record {
    public static let kind = "habit"
    public static let quantityLimit = 100_000
    public static let logLimit = 36_600

    public enum Measure: String, CaseIterable, Codable, Sendable {
        case manual, focus, tasks

        public var title: String {
            switch self {
            case .manual: return "Check in"
            case .focus: return "Focus minutes"
            case .tasks: return "Tasks completed"
            }
        }
    }
    public enum Symbol: String, CaseIterable, Codable, Sendable {
        case leaf, book, walk, pencil, music, water, sun, focus, tasks, heart
    }
    public enum Tint: String, CaseIterable, Codable, Sendable {
        case teal, blue, violet, orange, rose, green
    }
    public struct Goal: Codable, Equatable, Sendable {
        @RequiredCivilDay public private(set) var from: Date
        public var target: Int
        public var days: [Recurrence.Weekday]
        public var paused: Bool

        public init(from date: Date, target: Int = 1,
                    days: [Recurrence.Weekday] = Recurrence.Weekday.allCases, paused: Bool = false) {
            from = Calendar.current.startOfDay(for: date)
            self.target = target
            self.days = days.sorted { $0.order < $1.order }
            self.paused = paused
        }
    }
    public struct Log: Codable, Equatable, Sendable {
        @RequiredCivilDay public private(set) var day: Date
        public let amount: Int
        public let skipped: Bool

        public init(day: Date, amount: Int, skipped: Bool = false) {
            self.day = Calendar.current.startOfDay(for: day)
            self.amount = amount
            self.skipped = skipped
        }
    }

    public let id: UUID
    public private(set) var title: String
    public let measure: Measure
    public let unit: String
    public let tag: String?
    public private(set) var symbol: Symbol
    public private(set) var tint: Tint
    public private(set) var goals: [Goal]
    public private(set) var logs: [Log]
    public var goal: Goal { goals.last ?? Goal(from: .distantPast) }

    public init(title: String, measure: Measure = .manual, unit: String = "", tag: String? = nil,
                symbol: Symbol = .leaf, tint: Tint = .teal, goal: Goal) {
        id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.measure = measure
        self.unit = measure == .focus ? "min" : measure == .tasks ? "tasks" : unit.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = tag?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tag = clean?.isEmpty == false ? clean : nil
        self.symbol = symbol
        self.tint = tint
        goals = [goal]
        logs = []
    }

    public func validate() throws {
        func label(_ value: String, limit: Int) -> Bool {
            value.count <= limit && value.utf8.count <= limit * 12 &&
                !value.contains(where: { $0.isNewline }) &&
                value.trimmingCharacters(in: .whitespacesAndNewlines) == value
        }
        guard label(title, limit: 120), !title.isEmpty, label(unit, limit: 20),
              measure != .tasks || unit == "tasks", measure != .focus || unit == "min" else {
            throw DaymarkError("Give this habit a short name and a unit of up to 20 characters.")
        }
        if let tag {
            guard measure == .tasks, !tag.isEmpty, label(tag, limit: 64), !tag.hasPrefix("#") else {
                throw DaymarkError("Use one tag without # for a task goal.")
            }
        }
        guard !goals.isEmpty, goals.count <= Self.logLimit, logs.count <= Self.logLimit else {
            throw DaymarkError("Check the number of goals and daily records.")
        }
        var previous: Date?
        for goal in goals {
            guard (1...(measure == .focus ? 1440 : Self.quantityLimit)).contains(goal.target),
                  !goal.days.isEmpty, goal.days.count <= 7,
                  Set(goal.days).count == goal.days.count,
                  goal.days == goal.days.sorted(by: { $0.order < $1.order }),
                  previous.map({ $0 < goal.from }) ?? true else {
                throw DaymarkError("Choose at least one weekday and a valid daily goal.")
            }
            previous = goal.from
        }
        previous = nil
        for entry in logs {
            guard (0...Self.quantityLimit).contains(entry.amount),
                  entry.skipped ? entry.amount == 0 : (entry.amount > 0 && measure == .manual),
                  previous.map({ $0 < entry.day }) ?? true,
                  let first = goals.first, entry.day >= first.from else {
                throw DaymarkError("Check this habit’s daily history.")
            }
            previous = entry.day
        }
    }

    public func goal(on day: Date) -> Goal? {
        var lower = 0, upper = goals.count
        while lower < upper {
            let index = (lower + upper) / 2
            if goals[index].from > day { upper = index } else { lower = index + 1 }
        }
        return lower == 0 ? nil : goals[lower - 1]
    }

    public func scheduled(on day: Date, calendar: Calendar = .current) -> Bool {
        guard let goal = goal(on: day), !goal.paused else { return false }
        let mondayBased = (calendar.component(.weekday, from: day) + 5) % 7
        return goal.days.contains { $0.order == mondayBased }
    }

    public func editing(title: String, symbol: Symbol, tint: Tint, goal next: Goal) throws -> Self {
        guard next.from >= goal.from else { throw DaymarkError("The current goal starts later than this date.") }
        var value = self
        value.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.symbol = symbol
        value.tint = tint
        if goal.target != next.target || goal.days != next.days || goal.paused != next.paused {
            if next.from == goal.from { value.goals.removeLast() }
            value.goals.append(next)
        }
        try value.validate()
        return value
    }

    public func recording(day: Date, amount: Int, skipped: Bool = false, now: Date = Date()) throws -> Self {
        let date = Calendar.current.startOfDay(for: day)
        guard date <= now, scheduled(on: date) else { throw DaymarkError("Choose a scheduled day up to today.") }
        guard measure == .manual || amount == 0 else {
            throw DaymarkError("Automatic totals come from the original records.")
        }
        guard (0...Self.quantityLimit).contains(amount), !skipped || amount == 0 else {
            throw DaymarkError("Use a nonnegative amount, or skip this date.")
        }
        var value = self
        value.logs.removeAll { $0.day == date }
        if skipped || amount > 0 {
            let index = value.logs.firstIndex { $0.day > date } ?? value.logs.count
            value.logs.insert(Log(day: date, amount: amount, skipped: skipped), at: index)
        }
        try value.validate()
        return value
    }
}

public struct HabitService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    /// Undo shares the same conditional write, including restoring a deletion.
    public func replace(_ previous: Habit?, with updated: Habit?) throws {
        guard let id = previous?.id ?? updated?.id, previous == nil || updated == nil || updated?.id == id else {
            throw DaymarkError("Choose one habit.")
        }
        try updated?.validate()
        try database.transaction {
            guard try database.get(Habit.self, id: id) == previous else {
                throw DaymarkError("This habit changed elsewhere. Review the latest entry before saving.")
            }
            if let updated { try database.save(updated) }
            else { try database.delete(Habit.self, id: id) }
        }
    }
}
