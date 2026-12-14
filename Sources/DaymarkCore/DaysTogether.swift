import Foundation

/// Hand-entered assumptions. A free day costs no leave. A fixed commitment
/// cannot be bought with leave. A missing answer must never become a free day.
public enum TogetherMark: String, CaseIterable, Codable, Sendable {
    case free, work, busy, unknown
}

public struct TogetherException: Codable, Equatable, Sendable {
    @RequiredCivilDay public var date: Date
    public var mark: TogetherMark
    public init(date: Date, mark: TogetherMark) { self.date = date; self.mark = mark }
}

public struct TogetherPerson: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var allowance: Int
    /// Sunday first, independently of the display locale.
    public var week: [TogetherMark]
    public var exceptions: [TogetherException] = []

    public static let weekdays: [TogetherMark] = [.free, .work, .work, .work, .work, .work, .free]
    public init(_ name: String, allowance: Int = 1, week: [TogetherMark] = Self.weekdays) {
        id = UUID()
        self.name = name
        self.allowance = allowance
        self.week = week
    }

    public mutating func mark(_ mark: TogetherMark?, on date: Date, calendar: Calendar = .current) {
        exceptions.removeAll { calendar.isDate($0.date, inSameDayAs: date) }
        if let mark { exceptions.append(.init(date: calendar.startOfDay(for: date), mark: mark)) }
    }

    public func exception(on date: Date, calendar: Calendar = .current) -> TogetherMark? {
        exceptions.first { calendar.isDate($0.date, inSameDayAs: date) }?.mark
    }
}

/// Pins remember dates. Leave, availability and task impact always come from a fresh evaluation.
public struct TogetherPin: Codable, Equatable, Identifiable, Sendable {
    @RequiredCivilDay public var start: Date
    public var preferred: Bool
    public var id: Date { start }
    public init(start: Date, preferred: Bool = false) { self.start = start; self.preferred = preferred }
}

public struct TogetherPlan: Record {
    public static let kind = "daysTogether"
    public let id: UUID
    public internal(set) var revision: UUID
    public var title: String
    @RequiredCivilDay public var first: Date
    public var count: Int
    public var length: Int
    public var people: [TogetherPerson]
    public var followsHours: Bool
    public var protectedIDs: Set<UUID> = []
    public var pins: [TogetherPin] = []
    public var shareCounts = false

    public init(first: Date, followsHours: Bool = false, calendar: Calendar = .current) {
        id = UUID()
        revision = UUID()
        title = "Shared break"
        self.first = calendar.startOfDay(for: first)
        count = 21
        length = 4
        people = [.init("You"), .init("Partner")]
        self.followsHours = followsHours
    }

    /// A fully editable exercise. Never inserted or counted automatically.
    public static func sixDays(after day: Date, calendar: Calendar = .current) -> Self {
        let planner = Planner(calendar: calendar)
        let untilThursday = (5 - calendar.component(.weekday, from: day) + 6) % 7 + 1
        var plan = Self(first: planner.addingDays(untilThursday, to: day), calendar: calendar)
        plan.title = "Six days together"
        plan.count = 6
        let marks: [[TogetherMark]] = [
            [.free, .work, .free, .free, .work, .free],
            [.work, .free, .free, .free, .free, .work]
        ]
        for index in plan.people.indices {
            for (dayIndex, mark) in marks[index].enumerated() {
                plan.people[index].mark(mark, on: planner.addingDays(dayIndex, to: plan.first), calendar: calendar)
            }
        }
        return plan
    }

    public func issue(calendar: Calendar = .current) -> String? {
        func valid(_ text: String, limit: Int) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                text.count <= limit && text.utf8.count <= 1024 && !text.contains(where: \.isNewline)
        }
        guard valid(title, limit: 80) else { return "Use a title of 1–80 characters." }
        guard (1...31).contains(count), (1...min(count, 14)).contains(length),
              first == calendar.startOfDay(for: first) else { return "Choose up to 14 days within a 31-day search." }
        guard (2...6).contains(people.count), Set(people.map(\.id)).count == people.count else {
            return "Include two to six people."
        }
        let names = people.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() }
        guard people.allSatisfy({ valid($0.name, limit: 40) }), Set(names).count == people.count else {
            return "Give everyone a different name of 1–40 characters."
        }
        for person in people {
            guard (0...31).contains(person.allowance), person.week.count == 7 else {
                return "Check the weekly pattern and leave allowance."
            }
            let dated = person.exceptions.map(\.date)
            guard dated.count <= 366, Set(dated).count == dated.count,
                  dated.allSatisfy({ $0 == calendar.startOfDay(for: $0) }) else {
                return "Use at most 366 separate dated exceptions per person."
            }
        }
        let last = Planner(calendar: calendar).addingDays(count - length, to: first)
        guard pins.count <= 2, Set(pins.map(\.start)).count == pins.count,
              pins.filter(\.preferred).count <= 1, pins.allSatisfy({
                  $0.start >= first && $0.start <= last && $0.start == calendar.startOfDay(for: $0.start)
              }) else { return "Unpin dates outside the search before changing the window." }
        return protectedIDs.count > 256 ? "Protect up to 256 tasks in one plan." : nil
    }

    public func mark(for person: TogetherPerson, on date: Date, hours: WorkHours?, calendar: Calendar = .current) -> TogetherMark {
        if let exception = person.exception(on: date, calendar: calendar) { return exception }
        if followsHours && person.id == people.first?.id {
            guard let hours, hours.enabled else { return .unknown }
            return hours.hours(on: date, calendar: calendar).working ? .work : .free
        }
        let index = calendar.component(.weekday, from: date) - 1
        return person.week.indices.contains(index) ? person.week[index] : .unknown
    }
}
