import Foundation

/// A refinement of a familiar repeat preset. A missing value on an older task
/// means one interval from the planned day, without an end or any overrides.
public struct Recurrence: Codable, Equatable, Sendable {
    public enum Basis: String, Codable, CaseIterable, Sendable {
        case planned, completion
    }

    /// Stable ISO order keeps two-week schedules independent of changes in
    /// the system's first day of the week. No localized names are persisted.
    public enum Weekday: String, Codable, CaseIterable, Sendable {
        case mon, tue, wed, thu, fri, sat, sun
        public var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }

    public enum Month: String, Codable, CaseIterable, Sendable {
        case sameDay, lastDay, firstWeekday, lastWeekday
    }

    public static let intervalRange = 1...365
    public static let countRange = 1...1000

    public var every: Int
    public var basis: Basis
    public var weekdays: [Weekday]
    public var month: Month
    @CivilDay public var until: Date?
    /// Number of occurrences including the open task. A value of one means
    /// this task is the last in the series.
    public var remaining: Int?

    /// Remember an exceptional local date or time for just one link in the
    /// chain. Rescheduling that occurrence replaces the corresponding anchor.
    struct Adjustment: Codable, Equatable, Sendable {
        @RequiredCivilDay var day: Date
        var minute: Int?
        var nominalDay: Int?
        var nominalMinute: Int?
    }
    var adjustment: Adjustment?

    public init(every: Int = 1, basis: Basis = .planned, weekdays: [Weekday] = [],
                month: Month = .sameDay, until: Date? = nil, remaining: Int? = nil) {
        self.every = every
        self.basis = basis
        self.weekdays = weekdays.sorted { $0.order < $1.order }
        self.month = month
        self.until = until
        self.remaining = remaining
    }

    public var isCustom: Bool {
        every != 1 || basis != .planned || !weekdays.isEmpty || month != .sameDay || until != nil || remaining != nil
    }

    public func validate(for frequency: Repetition) throws {
        guard frequency != .never else { throw DaymarkError("Choose a repeat frequency before setting options.") }
        guard Self.intervalRange.contains(every) else { throw DaymarkError("Choose a repeat interval from 1 to 365.") }
        guard remaining.map(Self.countRange.contains) ?? true, remaining == nil || until == nil else {
            throw DaymarkError("Choose either an end date or a count from 1 to 1,000.")
        }
        guard weekdays.isEmpty || (frequency == .weekly && basis == .planned && weekdays.count <= 7 &&
                                   Set(weekdays).count == weekdays.count) else {
            throw DaymarkError("Select different days on a weekly schedule based on the planned day.")
        }
        guard month == .sameDay || (frequency == .monthly && basis == .planned) else {
            throw DaymarkError("Month positions require a monthly schedule based on the planned day.")
        }
        if let adjust = adjustment {
            guard adjust.nominalDay.map({ (1...31).contains($0) }) ?? true,
                  adjust.nominalMinute.map({ (0..<1440).contains($0) }) ?? true,
                  adjust.minute.map({ (0..<1440).contains($0) }) ?? true
            else { throw DaymarkError("The repeat adjustment is outside the supported range.") }
        }
    }

    func nextDay(after date: Date, frequency: Repetition, nominalDay: Int?, calendar: Calendar) -> Date? {
        let day = calendar.startOfDay(for: date)
        func adding(_ count: Int, to base: Date) -> Date? {
            calendar.date(byAdding: .day, value: count, to: base).map(calendar.startOfDay(for:))
        }
        switch frequency {
        case .never: return nil
        case .daily: return adding(every, to: day)
        case .weekdays:
            var cursor = day
            var needed = every
            for _ in 0..<(7 * every) {
                guard let next = adding(1, to: cursor) else { return nil }
                if !calendar.isDateInWeekend(next) { needed -= 1 }
                if needed == 0 { return next }
                cursor = next
            }
            return nil
        case .weekly:
            guard !weekdays.isEmpty else { return adding(7 * every, to: day) }
            let index = (calendar.component(.weekday, from: day) + 5) % 7
            let indexes = weekdays.map(\.order).sorted()
            // Within the active week visit every selected day. After the last
            // one, use the first selected day in the next active ISO week.
            let target = indexes.first { $0 > index } ?? (every * 7 + indexes[0])
            return adding(target - index, to: day)
        case .monthly, .yearly:
            guard let current = calendar.dateInterval(of: .month, for: day)?.start,
                  let first = calendar.date(byAdding: frequency == .monthly ? .month : .year, value: every, to: current),
                  let range = calendar.range(of: .day, in: .month, for: first) else { return nil }
            let last = range.count - 1
            switch month {
            case .sameDay:
                return adding(min(last, (nominalDay ?? calendar.component(.day, from: day)) - 1), to: first)
            case .lastDay: return adding(last, to: first)
            case .firstWeekday, .lastWeekday:
                for offset in 0..<7 {
                    let index = month == .lastWeekday ? last - offset : offset
                    if let candidate = adding(index, to: first), !calendar.isDateInWeekend(candidate) { return candidate }
                }
                return nil
            }
        }
    }
}

extension WorkItem {
    /// Keep the existing preset wire value for quick capture, templates and
    /// old records. A plain preset needs no extra payload.
    public mutating func setRecurrence(_ frequency: Repetition, options: Recurrence = Recurrence()) throws {
        guard !isDone, nextID == nil else {
            throw DaymarkError("Edit the open occurrence to change a repeat schedule.")
        }
        if frequency == .never {
            guard !options.isCustom else { throw DaymarkError("Remove repeat options when choosing never.") }
            repetition = .never
            recurrence = nil
            return
        }
        var rule = options
        rule.weekdays.sort { $0.order < $1.order }
        if frequency != repetition || rule.basis != (recurrence?.basis ?? .planned) ||
            rule.month != (recurrence?.month ?? .sameDay) {
            rule.adjustment = nil
        }
        try rule.validate(for: frequency)
        repetition = frequency
        recurrence = rule == Recurrence() ? nil : rule
    }

    /// Includes the last open occurrence, excludes earlier reopened links.
    public var isOpenRepeat: Bool { !isDone && nextID == nil && repetition != .never }

    /// A short label for task metadata. The editor exposes the full rule.
    public var repeatLabel: String {
        let preset = repetition.rawValue.capitalized
        guard let rule = recurrence, rule.isCustom else { return preset }
        if rule.remaining == 1 { return "Last occurrence" }
        if rule.basis == .completion { return "After completion" }
        if rule.month == .firstWeekday { return "First weekday" }
        if rule.month == .lastWeekday { return "Last weekday" }
        if rule.month == .lastDay { return "Last day" }
        if !rule.weekdays.isEmpty { return "Selected days" }
        guard rule.every > 1 else { return preset }
        return "Every \(rule.every) \(repetition.units)"
    }
}

extension Repetition {
    public var units: String {
        switch self {
        case .never, .daily: return "days"
        case .weekdays: return "weekdays"
        case .weekly: return "weeks"
        case .monthly: return "months"
        case .yearly: return "years"
        }
    }
}
