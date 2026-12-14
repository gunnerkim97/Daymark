import Foundation

/// Every count is a count of people. A person with multiple due items on
/// the same day still appears once. Today's column includes overdue items.
public struct PeopleReport: Sendable {
    public enum Scope: String, Sendable, CaseIterable {
        case all, due, promised, waiting
        public var direction: PersonRecord.Direction? {
            switch self {
            case .promised: return .promised
            case .waiting: return .waiting
            default: return nil
            }
        }
    }

    public enum Reason: String, Equatable, Sendable {
        case contact, promised, waiting
        public var label: String {
            switch self {
            case .contact: return "Check in"
            case .promised: return "I promised"
            case .waiting: return "Waiting for"
            }
        }
    }
    public struct Signal: Sendable, Equatable {
        public let day: Date
        public let reason: Reason
        public let followUpID: UUID?
    }
    public struct Row: Sendable, Identifiable {
        public let person: PersonRecord
        public let last: Date?
        public let contact: Date?
        public let signals: [Signal]
        public let waiting: Int
        public let promised: Int
        public var open: Int { waiting + promised }
        public var id: UUID { person.id }
        public var first: Signal? { signals.first }

        public func signal(in scope: Scope, on day: Date, today: Date) -> Signal? {
            switch scope {
            case .all: return first
            case .due: return signals.first { day == today ? $0.day <= today : $0.day == day }
            case .promised: return signals.first { $0.reason == .promised }
            case .waiting: return signals.first { $0.reason == .waiting }
            }
        }

        public func signals(on day: Date, today: Date) -> [Signal] {
            signals.filter { day == today ? $0.day <= today : $0.day == day }
        }
    }
    public struct Day: Sendable, Identifiable {
        public let id: Date
        public let count: Int
    }
    public let today: Date
    public let rows: [Row]
    public let days: [Day]
    public var due: [Row] { rows.filter { ($0.first?.day ?? .distantFuture) <= today } }
    public func rows(on date: Date) -> [Row] {
        matching(.due, on: date)
    }

    /// Sort by the visible commitment when filtering. An unrelated late
    /// promise must not move a future request to the top of Waiting.
    public func matching(_ scope: Scope, on date: Date? = nil, query: String = "") -> [Row] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let day = date ?? today
        let filtered = rows.filter { row in
            guard term.isEmpty || row.person.name.localizedStandardContains(term) ||
                    row.person.role.localizedStandardContains(term) else { return false }
            switch scope {
            case .all: return true
            case .due: return row.signal(in: .due, on: day, today: today) != nil
            case .waiting: return row.waiting > 0
            case .promised: return row.promised > 0
            }
        }
        guard scope.direction != nil else { return filtered }
        let keyed = filtered.map { ($0, $0.signal(in: scope, on: day, today: today)?.day ?? .distantFuture) }
        return keyed.sorted { left, right in
            if left.1 != right.1 { return left.1 < right.1 }
            return Self.alphabetical(left.0, right.0)
        }.map { $0.0 }
    }

    private static func alphabetical(_ left: Row, _ right: Row) -> Bool {
        let order = left.person.name.localizedStandardCompare(right.person.name)
        return order == .orderedSame ? left.id.uuidString < right.id.uuidString : order == .orderedAscending
    }

    public init(people: [PersonRecord], now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        self.today = today
        let calendarDays = (0..<7).map { Planner(calendar: calendar).addingDays($0, to: today) }
        var counts = [Date: Int]()
        var rows = [Row]()
        for person in people {
            let contact = person.nextDate(calendar: calendar)
            var signals = [Signal]()
            var waiting = 0, promised = 0
            for followUp in person.followUps where followUp.resolvedAt == nil {
                if followUp.direction == .waiting { waiting += 1 } else { promised += 1 }
                guard let due = followUp.due else { continue }
                let reason: Reason = followUp.direction == .waiting ? .waiting : .promised
                signals.append(Signal(day: calendar.startOfDay(for: due), reason: reason, followUpID: followUp.id))
            }
            if let contact { signals.append(Signal(day: contact, reason: .contact, followUpID: nil)) }
            signals.sort { $0.day < $1.day }
            for day in Set(signals.map { max($0.day, today) }) {
                counts[day, default: 0] += 1
            }
            rows.append(Row(person: person, last: person.lastContact, contact: contact,
                            signals: signals, waiting: waiting, promised: promised))
        }
        self.days = calendarDays.map { Day(id: $0, count: counts[$0] ?? 0) }
        self.rows = rows.sorted { left, right in
            let lhs = left.first?.day ?? .distantFuture, rhs = right.first?.day ?? .distantFuture
            if lhs != rhs { return lhs < rhs }
            return Self.alphabetical(left, right)
        }
    }
}
