import Foundation

/// A preview never allocates a future task or reserves planner time.
public struct RecurrenceForecast: Equatable, Sendable {
    public let day: Date
    public let minute: Int?
    public let deadline: Date?
    public var adjustedDay: Bool { continuation?.adjustment?.nominalDay != nil }
    public var adjustedTime: Bool { continuation?.adjustment?.nominalMinute != nil }
    let continuation: Recurrence?
}

extension WorkItem {
    /// For an after-completion schedule the first date assumes completion at
    /// the supplied instant. Later copies are assumed complete on their day.
    public func upcomingRepeats(count: Int = 3, ifCompletedAt now: Date = Date(),
                                calendar: Calendar = .current) throws -> [RecurrenceForecast] {
        guard (1...52).contains(count) else { throw DaymarkError("Preview between 1 and 52 occurrences.") }
        var cursor = self
        var completion = now
        var result: [RecurrenceForecast] = []
        for _ in 0..<count {
            guard let next = try cursor.nextRepeat(ifCompletedAt: completion, calendar: calendar) else { break }
            result.append(next)
            cursor.day = next.day
            cursor.minute = next.minute
            cursor.deadline = next.deadline
            cursor.recurrence = next.continuation
            completion = next.day
        }
        return result
    }

    func nextRepeat(ifCompletedAt now: Date, calendar: Calendar) throws -> RecurrenceForecast? {
        guard !isDone, nextID == nil, repetition != .never else { return nil }
        var rule = recurrence ?? Recurrence()
        try rule.validate(for: repetition)
        if rule.remaining == 1 { return nil }
        let planned = calendar.startOfDay(for: day ?? now)
        let base = rule.basis == .completion ? calendar.startOfDay(for: now) : planned
        if let end = rule.until, base >= calendar.startOfDay(for: end) { return nil }
        let correction = rule.adjustment.flatMap { adjust in
            day.map { calendar.isDate($0, inSameDayAs: adjust.day) } == true ? adjust : nil
        }
        let monthAnchor = rule.basis == .planned && rule.month == .sameDay &&
            (repetition == .monthly || repetition == .yearly)
        let nominalDay = monthAnchor ? correction?.nominalDay ?? calendar.component(.day, from: base) : nil
        let nominalMinute = correction?.minute == minute ? correction?.nominalMinute ?? minute : minute
        guard let next = rule.nextDay(after: base, frequency: repetition, nominalDay: nominalDay, calendar: calendar),
              next > base else { throw DaymarkError("Choose another repeat interval or stop repeating.") }
        if let end = rule.until, next > calendar.startOfDay(for: end) { return nil }

        let clock = Self.repeatMinute(nominalMinute, day: next, calendar: calendar)
        let clamped = nominalDay.flatMap { calendar.component(.day, from: next) == $0 ? nil : $0 }
        let shifted = nominalMinute != clock ? nominalMinute : nil
        rule.adjustment = clamped == nil && shifted == nil ? nil :
            Recurrence.Adjustment(day: next, minute: clock, nominalDay: clamped, nominalMinute: shifted)
        if let remaining = rule.remaining { rule.remaining = remaining - 1 }

        let nextDeadline = deadline.flatMap { value -> Date? in
            let distance = calendar.dateComponents([.day], from: planned, to: calendar.startOfDay(for: value)).day ?? 0
            return calendar.date(byAdding: .day, value: distance, to: next).map(calendar.startOfDay(for:))
        }
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        func inRange(_ day: Date) -> Bool {
            civil.component(.era, from: day) == 1 && (1...9999).contains(civil.component(.year, from: day))
        }
        guard inRange(next), nextDeadline.map(inRange) ?? true else {
            throw DaymarkError("The next repeat falls outside the supported years. Shorten the interval or set an end date.")
        }
        return RecurrenceForecast(day: next, minute: clock, deadline: nextDeadline,
                                  continuation: rule == Recurrence() ? nil : rule)
    }

    /// Choose the first valid minute after a gap. If a time zone skips the
    /// rest of the day, leave this occurrence flexible. Never move a task
    /// into the next day silently. On a fall-back day use the first instant.
    private static func repeatMinute(_ nominal: Int?, day: Date, calendar: Calendar) -> Int? {
        guard let nominal, (0..<1440).contains(nominal) else { return nil }
        let planner = Planner(calendar: calendar)
        if planner.date(on: day, minute: nominal) != nil { return nominal }
        // Some DST boundaries skip just 30 minutes. Foundation's relaxed
        // matcher can return another day for those gaps, so check local
        // minute boundaries explicitly using the same rule as Planner.
        for candidate in (nominal + 1)..<1440 where planner.date(on: day, minute: candidate) != nil {
            return candidate
        }
        return nil
    }
}
