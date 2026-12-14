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
        case first, second, third, fourth, last

        public var needsWeekday: Bool {
            switch self {
            case .first, .second, .third, .fourth, .last: return true
            default: return false
            }
        }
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
        if month.needsWeekday {
            guard weekdays.count == 1 else { throw DaymarkError("Choose one weekday for this monthly pattern.") }
        } else if !weekdays.isEmpty {
            guard frequency == .weekly, basis == .planned, weekdays.count <= 7, Set(weekdays).count == weekdays.count else {
                throw DaymarkError("Select different days on a weekly schedule based on the planned day.")
            }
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
        switch frequency {
        case .never: return nil
        case .daily:
            if every == 1 { return calendar.date(byAdding: .day, value: 1, to: day).map(calendar.startOfDay(for:)) }
            return calendar.recurrenceDate(days: every, after: day)
        case .weekdays:
            var cursor = day
            var needed = every
            for _ in 0..<(7 * every) {
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { return nil }
                if !calendar.isDateInWeekend(next) { needed -= 1 }
                if needed == 0 { return calendar.startOfDay(for: next) }
                cursor = next
            }
            return nil
        case .weekly:
            let index = calendar.recurrenceWeekday(day)
            let indexes = weekdays.isEmpty ? [index] : weekdays.map(\.order).sorted()
            // Within the active week visit every selected day. A time-zone
            // boundary may have removed one of those civil dates entirely.
            for group in 0...2 {
                for selected in indexes {
                    let delta = group * every * 7 + selected - index
                    guard delta > 0, let result = calendar.recurrenceDate(days: delta, after: day),
                          calendar.recurrenceWeekday(result) == selected else { continue }
                    return result
                }
            }
            return nil
        case .monthly, .yearly:
            guard let current = calendar.dateInterval(of: .month, for: day)?.start,
                  let target = calendar.date(byAdding: frequency == .monthly ? .month : .year, value: every, to: current),
                  let span = calendar.dateInterval(of: .month, for: target) else { return nil }
            let last = calendar.startOfDay(for: span.end.addingTimeInterval(-1))
            switch month {
            case .sameDay:
                var components = calendar.dateComponents([.era, .year, .month], from: target)
                let number = nominalDay ?? calendar.component(.day, from: day)
                components.day = min(calendar.component(.day, from: last), number)
                guard let candidate = calendar.date(from: components) else { return nil }
                return calendar.startOfDay(for: min(last, candidate))
            case .lastDay: return last
            case .firstWeekday, .lastWeekday:
                let fromEnd = month == .lastWeekday
                for offset in 0..<7 {
                    if let candidate = calendar.date(byAdding: .day, value: fromEnd ? -offset : offset,
                                                     to: fromEnd ? last : span.start), !calendar.isDateInWeekend(candidate) {
                        return calendar.startOfDay(for: candidate)
                    }
                }
                return nil
            case .first, .second, .third, .fourth, .last:
                guard let selected = weekdays.first?.order else { return nil }
                let ordinal = [.first, .second, .third, .fourth].firstIndex(of: month) ?? 0
                let fromEnd = month == .last
                var cursor = fromEnd ? last : span.start
                var index = 0
                // Count real local occurrences, including months where an
                // entire civil date was skipped during a change of time zone.
                while span.contains(cursor) {
                    if calendar.recurrenceWeekday(cursor) == selected {
                        if index == ordinal { return calendar.startOfDay(for: cursor) }
                        index += 1
                    }
                    guard let next = calendar.date(byAdding: .day, value: fromEnd ? -1 : 1, to: cursor),
                          next != cursor else { return nil }
                    cursor = next
                }
                return nil
            }
        }
    }
}

private extension Calendar {
    func recurrenceWeekday(_ day: Date) -> Int { (component(.weekday, from: day) + 5) % 7 }

    /// Count nominal civil dates in a fixed offset, then resolve local midnight.
    /// Counting elapsed dates can put a weekly task on the wrong weekday when
    /// a zone skipped a whole day, for example Pacific/Apia in December 2011.
    func recurrenceDate(days: Int, after day: Date) -> Date? {
        var civil = self
        civil.timeZone = .gmt
        let fields: Set<Component> = [.era, .year, .month, .day]
        guard let base = civil.date(from: dateComponents(fields, from: day)),
              let target = civil.date(byAdding: .day, value: days, to: base),
              let local = date(from: civil.dateComponents(fields, from: target)) else { return nil }
        return startOfDay(for: local)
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
        if rule.month.needsWeekday, let weekday = rule.weekdays.first {
            return rule.month.rawValue.capitalized + " " + Calendar.current.shortStandaloneWeekdaySymbols[(weekday.order + 1) % 7]
        }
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
