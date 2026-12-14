import Foundation

/// A working day uses local, half-open clock intervals. A protected break is
/// unavailable to the planner but is never a task, calendar event or booking.
public struct WorkHoursBreak: Equatable, Codable, Sendable {
    public var start: Int
    public var end: Int
    public var title: String

    public init(start: Int, end: Int, title: String = "Break") {
        self.start = start
        self.end = end
        self.title = title
    }
}

public struct WorkHoursDay: Equatable, Codable, Sendable {
    public var working: Bool
    public var start: Int
    public var end: Int
    public var breaks: [WorkHoursBreak]

    public init(working: Bool = true, start: Int = 540, end: Int = 1020, breaks: [WorkHoursBreak] = []) {
        self.working = working
        self.start = start
        self.end = end
        self.breaks = breaks
    }

    public var issue: String? {
        guard (0..<1440).contains(start), end <= 1440, start < end else {
            return "Set the end later than the start."
        }
        guard breaks.count <= 8 else { return "Use up to eight breaks per day." }
        var cursor = start
        for pause in breaks.sorted(by: { $0.start < $1.start }) {
            guard !pause.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  pause.title.count <= 48, !pause.title.contains("\0"), !pause.title.contains(where: \.isNewline) else {
                return "Name each break in 48 characters or fewer."
            }
            guard pause.start >= start, pause.start < pause.end, pause.end <= end else {
                return "Keep breaks inside the workday and end each one after it starts."
            }
            guard pause.start >= cursor else { return "Choose breaks that don’t overlap." }
            cursor = pause.end
        }
        return nil
    }

    public var intervals: [Range<Int>] {
        guard working, issue == nil else { return [] }
        var cursor = start
        var windows: [Range<Int>] = []
        for pause in breaks.sorted(by: { $0.start < $1.start }) {
            if cursor < pause.start { windows.append(cursor..<pause.start) }
            cursor = pause.end
        }
        if cursor < end { windows.append(cursor..<end) }
        return windows
    }

    public var minutes: Int { intervals.reduce(0) { $0 + $1.count } }
}

public struct WorkHoursException: Equatable, Codable, Sendable, Identifiable {
    public var id: Date { date }
    @RequiredCivilDay public var date: Date
    public var hours: WorkHoursDay

    public init(date: Date, hours: WorkHoursDay, calendar: Calendar = .current) {
        self.date = calendar.startOfDay(for: date)
        self.hours = hours
    }
}

/// One rule set per workspace. The weekly array follows Calendar weekday
/// numbers (Sunday at index zero). The editor displays the locale's week order.
public struct WorkHours: Record {
    public static let kind = "workHours"
    public static let recordID = UUID(uuidString: "2E8F29F0-CBAC-418C-9D9F-24EDDEF90001")!
    public private(set) var id: UUID = Self.recordID
    public var enabled: Bool
    public var week: [WorkHoursDay]
    public var exceptions: [WorkHoursException]

    public init(enabled: Bool = true, start: Int = 540, end: Int = 1020) {
        self.enabled = enabled
        week = (0..<7).map { WorkHoursDay(working: (1...5).contains($0), start: start, end: end) }
        exceptions = []
    }

    public var issue: String? {
        guard id == Self.recordID, week.count == 7 else { return "Reset the weekly schedule before saving." }
        guard exceptions.count <= 730, Set(exceptions.map(\.date)).count == exceptions.count else {
            return "Use up to 730 different exception dates."
        }
        let calendar = Calendar.current
        for (index, day) in week.enumerated() {
            if let issue = day.issue { return calendar.weekdaySymbols[index] + " — " + issue }
        }
        for exception in exceptions {
            if let issue = exception.hours.issue {
                return exception.date.formatted(date: .abbreviated, time: .omitted) + " — " + issue
            }
        }
        return nil
    }

    public func hours(on day: Date, calendar: Calendar = .current) -> WorkHoursDay {
        if let matching = exceptions.first(where: { calendar.isDate(day, inSameDayAs: $0.date) }) {
            return matching.hours
        }
        let index = calendar.component(.weekday, from: day) - 1
        return week.indices.contains(index) ? week[index] : WorkHoursDay(working: false)
    }

    public static func active(in db: Database) throws -> WorkHours? {
        guard let profile = try db.get(WorkHours.self, id: recordID), profile.enabled else { return nil }
        if let issue = profile.issue { throw DaymarkError(issue) }
        return profile
    }

    /// A stale editor cannot overwrite the latest schedule or bring a reset one back.
    public func save(replacing original: WorkHours?, in db: Database) throws {
        if let issue { throw DaymarkError(issue) }
        try db.transaction {
            guard try db.get(WorkHours.self, id: Self.recordID) == original else {
                throw DaymarkError("Working hours changed. Reopen the week before saving.")
            }
            try db.save(self)
        }
    }
}
