import Foundation

public enum RoutineSchedule: Codable, Equatable, Sendable {
    case daily(minute: Int)
    case weekdays(minute: Int)
    case interval(minutes: Int)
    case cron(String)

    public var label: String {
        switch self {
        case .daily(let minute): return "Daily · " + Self.time(minute)
        case .weekdays(let minute): return "Weekdays · " + Self.time(minute)
        case .interval(let n):
            if n == 60 { return "Hourly" }
            if n % 60 == 0 { return "Every \(n / 60) hours" }
            return n == 1 ? "Every minute" : "Every \(n) minutes"
        case .cron(let expression): return "Cron · " + expression
        }
    }

    private static func time(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// Returns a time strictly after 'date'. Wall-clock schedules run only on the first
    /// occurrence of a repeated local time and skip nonexistent times during a DST transition.
    public func next(after date: Date, calendar: Calendar = .current) throws -> Date {
        switch self {
        case .interval(let minutes):
            guard (1...43_200).contains(minutes) else { throw DaymarkError("Choose an interval of 1 to 43,200 minutes.") }
            return date.addingTimeInterval(TimeInterval(minutes * 60))
        case .daily(let minute), .weekdays(let minute):
            guard (0..<1440).contains(minute) else { throw DaymarkError("Choose a valid time of day.") }
            let days = self == .weekdays(minute: minute) ? "1-5" : "*"
            return try Cron("\(minute % 60) \(minute / 60) * * \(days)").next(after: date, calendar: calendar)
        case .cron(let pattern):
            return try Cron(pattern).next(after: date, calendar: calendar)
        }
    }
}

private struct Cron {
    let minutes: [Int]
    let hours: [Int]
    let months: Set<Int>
    let days: Set<Int>
    let weekdays: Set<Int>
    let eitherDay: Bool

    init(_ pattern: String) throws {
        let fields = pattern.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard pattern.utf8.count <= 256, fields.count == 5 else {
            throw DaymarkError("Use five cron fields for minute, hour, day, month and weekday.")
        }
        let monthNames = ["JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC"]
        let weekdayNames = ["SUN","MON","TUE","WED","THU","FRI","SAT"]
        minutes = try Self.parse(fields[0], 0...59, "minute").sorted()
        hours = try Self.parse(fields[1], 0...23, "hour").sorted()
        days = try Self.parse(fields[2], 1...31, "day")
        months = try Self.parse(fields[3], 1...12, "month", names: monthNames)
        let values = try Self.parse(fields[4], 0...7, "weekday", names: weekdayNames)
        weekdays = Set(values.map { $0 == 7 ? 0 : $0 })
        eitherDay = !fields[2].hasPrefix("*") && !fields[4].hasPrefix("*")
    }

    private static func parse(_ field: String, _ domain: ClosedRange<Int>, _ name: String,
                              names: [String] = []) throws -> Set<Int> {
        let error = DaymarkError("Invalid cron \(name). Use \(domain.lowerBound)–\(domain.upperBound), lists, ranges or */steps.")
        func number(_ token: Substring) throws -> Int {
            if let index = names.firstIndex(of: String(token)) { return index + domain.lowerBound }
            guard token.allSatisfy(\.isNumber), let n = Int(token), domain.contains(n) else { throw error }
            return n
        }
        var values = Set<Int>()
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            let steps = part.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(steps.count) else { throw error }
            let step = steps.count == 2 ? Int(steps[1]) ?? 0 : 1
            guard (1...domain.count).contains(step) else { throw error }
            var bounds = domain
            if steps[0] != "*" {
                let parts = steps[0].split(separator: "-", omittingEmptySubsequences: false)
                guard parts.count == 1 || parts.count == 2 else { throw error }
                let lower = try number(parts[0])
                let upper = try parts.count == 2 ? number(parts[1]) : (steps.count == 2 ? domain.upperBound : lower)
                guard lower <= upper else { throw error }
                bounds = lower...upper
            }
            values.formUnion(stride(from: bounds.lowerBound, through: bounds.upperBound, by: step))
        }
        guard !values.isEmpty else { throw error }
        return values
    }

    func next(after date: Date, calendar: Calendar) throws -> Date {
        let start = calendar.startOfDay(for: date)
        let now = calendar.dateComponents([.hour, .minute], from: date)
        var day = start
        // Step days, then examine only matching wall-clock times. Eight years covers
        // leap-day schedules spanning a century year which is not itself a leap year.
        for _ in 0...2930 {
            let civil = calendar.dateComponents([.month, .day, .weekday], from: day)
            let dom = days.contains(civil.day ?? -1), dow = weekdays.contains((civil.weekday ?? 0) - 1)
            if months.contains(civil.month ?? -1), eitherDay ? dom || dow : dom && dow {
                for hour in hours where day != start || hour >= (now.hour ?? 0) {
                    for minute in minutes {
                        if day == start, hour == now.hour, minute <= (now.minute ?? 0) { continue }
                        if let candidate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                                         matchingPolicy: .strict, repeatedTimePolicy: .first),
                           candidate > date, calendar.isDate(candidate, inSameDayAs: day) {
                            return candidate
                        }
                    }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        throw DaymarkError("This schedule has no matching day in the next eight years.")
    }
}
