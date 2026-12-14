import Foundation

/// Times belong to one local civil day. 1440 is an exclusive end at midnight.
/// Stop identifiers are stable even if two stops visit the same place.
public struct ErrandWindow: Codable, Sendable, Equatable {
    public var opens: Int
    public var closes: Int
    public init(_ opens: Int, _ closes: Int) {
        self.opens = opens
        self.closes = closes
    }
    var valid: Bool { opens >= 0 && opens < closes && closes <= 1440 }
    public static let allDay = Self(0, 1440)
}

public struct ErrandStop: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public var place: String
    public var service: Int
    public var first: ErrandWindow
    public var second: ErrandWindow?
    public var optional: Bool
    public var after: UUID?
    public var taskID: UUID?

    public init(id: UUID = UUID(), place: String, service: Int = 15, first: ErrandWindow = .allDay,
                second: ErrandWindow? = nil, optional: Bool = false, after: UUID? = nil, taskID: UUID? = nil) {
        self.id = id
        self.place = place
        self.service = service
        self.first = first
        self.second = second
        self.optional = optional
        self.after = after
        self.taskID = taskID
    }
    public var windows: [ErrandWindow] { second.map { [first, $0] } ?? [first] }
}

/// nil on the left is the departure place. nil on the right is the destination.
/// Reversing a leg does not pick up an estimate entered in the other direction.
public struct ErrandTravel: Codable, Equatable, Sendable {
    public let from: UUID?
    public let to: UUID?
    public var minutes: Int

    public init(from: UUID?, to: UUID?, minutes: Int) {
        self.from = from
        self.to = to
        self.minutes = minutes
    }
    struct Pair: Hashable {
        let from: UUID?
        let to: UUID?
    }
    var pair: Pair { Pair(from: from, to: to) }
}

public struct DispatchPlan: Record {
    public static let kind = "dispatchPlan"
    public static let maximumStops = 6
    public let id: UUID
    public internal(set) var revision = UUID()
    public var title: String
    @RequiredCivilDay public var day: Date
    public var origin: String
    public var destination: String?
    public var leave: Int
    public var due: Int?
    public var defaultTravel: Int?
    public var waitLimit: Int?
    public var stops: [ErrandStop]
    public var travel: [ErrandTravel]
    public var shareCounts = false
    public var useWorkHours = true
    public internal(set) var booking: ErrandBooking?
    public var finish: String { destination ?? origin }

    public init(id: UUID = UUID(), title: String, day: Date, origin: String, destination: String? = nil,
                leave: Int, due: Int? = nil, defaultTravel: Int? = nil, waitLimit: Int? = nil,
                stops: [ErrandStop], travel: [ErrandTravel] = [], calendar: Calendar = .current) {
        self.id = id
        self.title = title
        self.day = calendar.startOfDay(for: day)
        self.origin = origin
        self.destination = destination
        self.leave = leave
        self.due = due
        self.defaultTravel = defaultTravel
        self.waitLimit = waitLimit
        self.stops = stops
        self.travel = travel
    }

    public func stop(_ id: UUID) -> ErrandStop? { stops.first { $0.id == id } }

    /// Carry forward the estimates a person entered, without inheriting
    /// an appointment, completed visit, task link or tool access.
    public func newDraft(on date: Date, calendar: Calendar = .current) throws -> DispatchPlan {
        try validate()
        let ids = Dictionary(uniqueKeysWithValues: stops.map { ($0.id, UUID()) })
        func mapped(_ old: UUID?) -> UUID? { old.flatMap { ids[$0] } }
        let visits = stops.map { row in
            ErrandStop(id: ids[row.id] ?? UUID(), place: row.place, service: row.service,
                       first: row.first, second: row.second, optional: row.optional, after: mapped(row.after))
        }
        let estimates = travel.map { row in
            ErrandTravel(from: mapped(row.from), to: mapped(row.to), minutes: row.minutes)
        }
        var copy = DispatchPlan(title: title, day: date, origin: origin, destination: destination, leave: leave,
                                due: due, defaultTravel: defaultTravel, waitLimit: waitLimit, stops: visits,
                                travel: estimates, calendar: calendar)
        copy.useWorkHours = useWorkHours
        return copy
    }

    public mutating func removeStop(_ id: UUID) {
        stops.removeAll { $0.id == id }
        travel.removeAll { $0.from == id || $0.to == id }
        for index in stops.indices where stops[index].after == id { stops[index].after = nil }
    }

    public mutating func setEstimate(from: UUID?, to: UUID?, minutes: Int?) {
        travel.removeAll { $0.from == from && $0.to == to }
        if let minutes { travel.append(.init(from: from, to: to, minutes: minutes)) }
    }

    public func validate() throws {
        func named(_ text: String) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 120
                && text.utf8.count <= 600 && !text.contains(where: \.isNewline) && !text.contains("\0")
        }
        guard named(title), named(origin), named(finish) else {
            throw DaymarkError("Enter a trip name, a starting place and an end place of up to 120 characters each.")
        }
        guard (0..<1440).contains(leave), (due ?? 1440) > leave, (due ?? 1440) <= 1440 else {
            throw DaymarkError("Choose a return time after departure, no later than midnight.")
        }
        guard (0...1440).contains(waitLimit ?? 0), (0...720).contains(defaultTravel ?? 0) else {
            throw DaymarkError("Use up to 720 minutes per leg and up to 1,440 minutes of waiting.")
        }
        guard (1...Self.maximumStops).contains(stops.count), Set(stops.map(\.id)).count == stops.count else {
            throw DaymarkError("Add one to six distinct stops.")
        }
        guard stops.contains(where: { !$0.optional }) else { throw DaymarkError("Keep at least one required stop.") }
        let tasks = stops.compactMap(\.taskID)
        guard Set(tasks).count == tasks.count else { throw DaymarkError("Link each task to just one stop.") }
        let ids = Set(stops.map(\.id))
        for stop in stops {
            guard named(stop.place) else { throw DaymarkError("Name each stop in 120 characters or fewer.") }
            guard (1...1440).contains(stop.service) else {
                throw DaymarkError("Allow between 1 and 1,440 minutes at \(stop.place).")
            }
            guard stop.windows.allSatisfy(\.valid), stop.first.closes <= (stop.second?.opens ?? 1440) else {
                throw DaymarkError("Check opening times at \(stop.place). Separate the two visits by a closure.")
            }
            if let after = stop.after, !ids.contains(after) || after == stop.id {
                throw DaymarkError("Choose a different prerequisite for \(stop.place).")
            }
        }
        guard travel.count <= stops.count * (stops.count + 1), Set(travel.map(\.pair)).count == travel.count else {
            throw DaymarkError("Keep one estimate per direction.")
        }
        for leg in travel {
            guard leg.from != leg.to, leg.from.map(ids.contains) ?? true, leg.to.map(ids.contains) ?? true,
                  (0...720).contains(leg.minutes) else {
                throw DaymarkError("Use different stops and allow between 0 and 720 minutes per leg.")
            }
        }
        // Disallow hidden cycles even when the affected stops are optional.
        try ErrandOrder(stops: stops, prerequisites: [:]).check()
    }
}

/// A what-if calculation changes one departure or service duration. It does
/// not edit the trip, the linked tasks or any approved reservation.
public struct ErrandDelay: Equatable, Sendable {
    public let stop: UUID?
    public let minutes: Int
    public init(at stop: UUID? = nil, minutes: Int) {
        self.stop = stop
        self.minutes = minutes
    }
}

public struct ErrandVisit: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let travel: Int
    public let usesDefault: Bool
    public let arrival: Int
    public let start: Int
    public let end: Int
    public let window: ErrandWindow
    public var depart: Int { arrival - travel }
    public var waiting: Int { start - arrival }
    public var service: Int { end - start }
}

public struct ErrandRoute: Codable, Sendable, Equatable {
    public let visits: [ErrandVisit]
    public let skipped: [UUID]
    public let returnTravel: Int
    public let usesDefault: Bool
    public let leave: Int
    public let finish: Int
    public let margin: Int?
    public var duration: Int { finish - leave }
    public var travel: Int { visits.reduce(returnTravel) { $0 + $1.travel } }
    public var waiting: Int { visits.reduce(0) { $0 + $1.waiting } }
    public var service: Int { visits.reduce(0) { $0 + $1.service } }
    public var defaults: Int { visits.reduce(usesDefault ? 1 : 0) { $0 + ($1.usesDefault ? 1 : 0) } }
    public var order: [UUID] { visits.map(\.id) }
}
