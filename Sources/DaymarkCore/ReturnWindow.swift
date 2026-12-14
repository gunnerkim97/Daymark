import Foundation

/// Only the hands-on visits are WorkItems. The gap is elapsed time and never
/// becomes a third task. Keep titles, prompts and Apple Calendar data out of
/// this link. A fixed visit belongs to the schedule that was there before us.
public struct ReturnWindow: Record {
    public static let kind = "returnWindow"

    public struct Visit: Identifiable, Sendable, Codable, Equatable {
        public enum Origin: String, Sendable, Codable {
            case created, inbox, dated, fixed
        }
        public let id: UUID
        public let start: Date
        public let duration: Int
        public let origin: Origin
        let version: Int64
        public var end: Date { start.addingTimeInterval(TimeInterval(duration) * 60) }

        public func matches(_ item: WorkItem?, planner: Planner = Planner()) -> Bool {
            guard let item, item.id == id, item.duration == duration,
                  let day = item.day, let minute = item.minute else { return false }
            return planner.date(on: day, minute: minute) == start
        }

        func stamped(_ value: Int64) -> Visit {
            Visit(id: id, start: start, duration: duration, origin: origin, version: value)
        }
    }

    public let id: UUID
    public internal(set) var revision: UUID
    public internal(set) var launch: Visit
    public internal(set) var check: Visit
    public let processMinutes: Int
    public let graceMinutes: Int
    public let nextDay: Bool
    public let zone: String
    public internal(set) var actualReady: Date?
    public internal(set) var shareCounts: Bool

    public var scheduledReady: Date { launch.end.addingTimeInterval(TimeInterval(processMinutes) * 60) }
    public var ready: Date { actualReady ?? scheduledReady }
    public var latest: Date { ready.addingTimeInterval(TimeInterval(graceMinutes) * 60) }
    public var taskIDs: [UUID] { [launch.id, check.id] }
    public var workingMinutes: Int { launch.duration + check.duration }
    public var fits: Bool { ready <= check.start && check.start <= latest }

    public func matches(_ items: [UUID: WorkItem], planner: Planner = Planner()) -> Bool {
        zone == planner.calendar.timeZone.identifier &&
            launch.matches(items[launch.id], planner: planner) && check.matches(items[check.id], planner: planner)
    }

    public enum Phase: Equatable, Sendable {
        case changed, complete, late, early, next, starting, processing, ready, due
    }

    public func phase(in items: [UUID: WorkItem], now: Date, planner: Planner = Planner()) -> Phase {
        guard matches(items, planner: planner) else { return .changed }
        if items[check.id]?.isDone == true { return .complete }
        if now > latest || check.start > latest { return .late }
        if check.start < ready { return .early }
        if now >= check.start { return .due }
        if now >= ready { return .ready }
        if now >= launch.end { return .processing }
        return now >= launch.start ? .starting : .next
    }
}

/// Values used only for planning. An existing task is an exact snapshot,
/// not a title search. The UUID of a new task is stable throughout review.
public struct ReturnRequest: Sendable, Equatable {
    public enum Choice: Sendable, Equatable {
        case create(id: UUID, title: String, minutes: Int)
        case existing(WorkItem)

        public var id: UUID {
            switch self {
            case .create(let id, _, _): id
            case .existing(let item): item.id
            }
        }
        public var title: String {
            switch self {
            case .create(_, let title, _): title.trimmingCharacters(in: .whitespacesAndNewlines)
            case .existing(let item): item.title
            }
        }
    }

    public let launch: Choice
    public let check: Choice
    public let day: Date
    public let earliest: Int
    public let processMinutes: Int
    public let graceMinutes: Int
    public let nextDay: Bool
    public let replacing: ReturnWindow?

    public init(launch: Choice, check: Choice, day: Date, earliest: Int = 0, processMinutes: Int = 75,
                graceMinutes: Int = 30, nextDay: Bool = false, replacing: ReturnWindow? = nil) {
        self.launch = launch
        self.check = check
        self.day = day
        self.earliest = earliest
        self.processMinutes = processMinutes
        self.graceMinutes = graceMinutes
        self.nextDay = nextDay
        self.replacing = replacing
    }
}

public struct ReturnPair: Identifiable, Sendable, Equatable {
    public struct Slot: Sendable, Equatable {
        public let start: Date
        public let duration: Int
        public var end: Date { start.addingTimeInterval(TimeInterval(duration) * 60) }
    }

    public var id: Date { check.start }
    public let launch: Slot
    public let check: Slot
    public let ready: Date
    public let latest: Date
    public var workingMinutes: Int { launch.duration + check.duration }
    public var gapSeconds: TimeInterval { check.start.timeIntervalSince(launch.end) }
    public var isLate: Bool { check.start > latest }
}

public struct ReturnOptions: Sendable, Equatable {
    public struct Row: Identifiable, Sendable, Equatable {
        public var id: Date { launch.start }
        public let launch: ReturnPair.Slot
        public let ready: Date
        public let latest: Date
        public let pairs: [ReturnPair]
        /// First free visit after a missed window. Only a run that already
        /// started can book one of these, after a separate acknowledgment.
        public let late: ReturnPair?
    }

    public let request: ReturnRequest
    public let rows: [Row]
    public let inProgress: Bool
    public let launchOrigin: ReturnWindow.Visit.Origin
    public let checkOrigin: ReturnWindow.Visit.Origin
    public var count: Int { rows.reduce(0) { $0 + $1.pairs.count } }
    public var recommended: ReturnPair? {
        rows.first { !$0.pairs.isEmpty }?.pairs.first
    }
    public func permits(_ pair: ReturnPair, acceptLate: Bool) -> Bool {
        guard let row = rows.first(where: { $0.id == pair.launch.start }) else { return false }
        if pair.isLate { return acceptLate && inProgress && row.late == pair && row.pairs.isEmpty }
        return row.pairs.contains(pair)
    }
}
