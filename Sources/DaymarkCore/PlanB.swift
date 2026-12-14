import Foundation

/// A private question about one civil day. Alternatives are possible times
/// for the same event. Only explicit reservations ever touch regular tasks.
public struct PlanB: Record {
    public static let kind = "planB"
    public let id: UUID
    public internal(set) var revision = UUID()
    public var title: String
    @RequiredCivilDay public var day: Date
    public var start = 540
    public var end = 1020
    public var gap = 0
    public var decision = 585
    public var eventDuration = 30
    public var alternatives = [600, 630]
    public var busy = [Busy]()
    public var jobs = [Job]()
    public internal(set) var reserved = [Receipt]()
    public internal(set) var confirmed: Int?
    public internal(set) var finalBookings = [Receipt]()
    public enum Reflection: String, Codable, Sendable {
        case started, waited, skipped
    }
    public internal(set) var reflection: Reflection?
    public var booked: Bool { confirmed != nil || !reserved.isEmpty }

    public init(title: String = "", day: Date) {
        id = UUID()
        self.title = title
        self.day = Calendar.current.startOfDay(for: day)
    }

    public struct Busy: Codable, Sendable, Equatable, Identifiable {
        public let id: UUID
        public var start: Int
        public var end: Int
        public init(_ start: Int, _ end: Int) {
            id = UUID()
            self.start = start
            self.end = end
        }
    }

    /// Linked work stores only the record ID, estimate and local bounds.
    /// Draft work keeps a private title until the user books it.
    public struct Job: Codable, Sendable, Equatable, Identifiable {
        public let id: UUID
        public var taskID: UUID?
        public var title: String
        public var minutes: Int
        public var finishBy: Int
        public var excluded = Set<Int>()

        public init(_ title: String, minutes: Int = 30, finishBy: Int) {
            id = UUID()
            self.title = title
            self.minutes = minutes
            self.finishBy = finishBy
        }

        public init(task: WorkItem, finishBy: Int) {
            self.init("", minutes: task.duration, finishBy: finishBy)
            taskID = task.id
        }
    }

    public struct Slot: Identifiable, Codable, Sendable, Hashable {
        public let id: UUID
        public let start: Int
        public let end: Int
    }

    public struct Receipt: Identifiable, Codable, Sendable, Equatable {
        public var id: UUID { taskID }
        public let taskID: UUID
        public let slot: Slot
        let created: Bool
        let wasUndated: Bool
        let sequence: Int64
    }

    public static func morning(day: Date, restricted: Bool = false) -> PlanB {
        var value = PlanB(title: "Morning call", day: day)
        value.end = 660
        value.busy = [Busy(570, 600)]
        var captions = Job("Captions", finishBy: 660)
        if restricted { captions.excluded.insert(600) }
        value.jobs = [Job("Artwork", finishBy: 630), captions]
        return value
    }

    public func followUpDue(now: Date, planner: Planner = Planner()) -> Bool {
        !reserved.isEmpty && reflection == nil && now >= planner.addingDays(7, to: day)
    }

    /// A repeated question keeps private inputs and receives new identities.
    /// Linked rows become unnamed drafts so the old task cannot be reused.
    public func copy(on date: Date) -> Self {
        var value = PlanB(title: title, day: date)
        value.start = start
        value.end = end
        value.gap = gap
        value.decision = decision
        value.eventDuration = eventDuration
        value.alternatives = alternatives
        value.busy = busy.map { Busy($0.start, $0.end) }
        value.jobs = jobs.map { source in
            var job = Job(source.taskID == nil ? source.title : "", minutes: source.minutes, finishBy: source.finishBy)
            job.excluded = source.excluded
            return job
        }
        return value
    }

    public func validate(planner: Planner = Planner()) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.count <= 120, MemoryScreen.allowed(title) else {
            throw DaymarkError("Give the event a short name without credentials.")
        }
        guard (0..<1440).contains(start), (1...1440).contains(end), start < end,
              (0...60).contains(gap), (0..<end).contains(decision) else {
            throw DaymarkError("Choose one planning window and a decision time before it ends.")
        }
        guard (2...3).contains(alternatives.count), Set(alternatives).count == alternatives.count,
              (1...1440).contains(eventDuration),
              alternatives.allSatisfy({ (max(decision, start)..<end).contains($0) && $0 + eventDuration <= end }) else {
            throw DaymarkError("Choose two or three distinct event times inside the window, at or after the decision.")
        }
        guard busy.count <= 12, Set(busy.map(\.id)).count == busy.count,
              busy.allSatisfy({ $0.start >= 0 && $0.start < $0.end && $0.end <= 1440 }) else {
            throw DaymarkError("Use up to twelve busy periods within the day.")
        }
        let clock = ErrandClock(day: day, planner: planner)
        for time in [decision, start, end] + busy.flatMap({ [$0.start, $0.end] }) { try clock.check(time) }
        for time in alternatives where clock.unsafe.contains(where: { (time...(time + eventDuration)).contains($0) }) {
            throw DaymarkError("An event crosses a clock change. Choose a time outside the repeated or missing hour.")
        }

        let linked = jobs.compactMap(\.taskID)
        guard (1...6).contains(jobs.count), Set(jobs.map(\.id)).count == jobs.count,
              Set(linked).count == linked.count else {
            throw DaymarkError("Choose one to six different tasks.")
        }
        for (index, job) in jobs.enumerated() {
            let name = job.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard job.taskID == nil ? (!name.isEmpty && job.title.count <= 200 && MemoryScreen.allowed(name)) : job.title.isEmpty else {
                throw DaymarkError("Choose an existing task or enter a short title without credentials for task \(index + 1).")
            }
            guard (1...1440).contains(job.minutes), (1...1440).contains(job.finishBy),
                  job.excluded.allSatisfy({ (0..<1440).contains($0) && $0.isMultiple(of: 15) }) else {
                throw DaymarkError("Check the estimate, finish time and excluded starts for task \(index + 1).")
            }
            try clock.check(job.finishBy)
        }
        let receipts = reserved + finalBookings
        guard Set(receipts.map(\.taskID)).count == receipts.count,
              Set(receipts.map(\.slot.id)).count == receipts.count,
              reserved.allSatisfy({ $0.slot.start < decision }),
              confirmed.map({ alternatives.contains($0) && receipts.count == jobs.count }) ?? finalBookings.isEmpty,
              receipts.allSatisfy({ row in
                  guard let job = jobs.first(where: { $0.id == row.slot.id }) else { return false }
                  return (start..<end).contains(row.slot.start) && row.slot.start.isMultiple(of: 15)
                      && row.slot.end == row.slot.start + job.minutes && row.slot.end <= min(job.finishBy, end)
                      && !job.excluded.contains(row.slot.start)
                      && (row.created ? job.taskID == nil : job.taskID == row.taskID)
              }) else { throw DaymarkError("Check this reservation in Planner before changing it.") }
    }
}

/// At most one recommendation per precise first action, plus waiting.
/// Every returned completion contains the very same full prefix.
public struct PlanBOption: Identifiable, Sendable, Equatable {
    public struct Key: Hashable, Sendable {
        public let job: UUID?
        public let start: Int?
    }
    public var id: Key { .init(job: prefix.first?.id, start: prefix.first?.start) }
    public let prefix: [PlanB.Slot]
    public let outcomes: [PlanBOutcome]
    public var count: Int { outcomes.filter { $0.schedule != nil }.count }
    public var shared: Bool { count == outcomes.count }
}

public struct PlanBOutcome: Identifiable, Sendable, Equatable {
    public var id: Int { event }
    public let event: Int
    public let schedule: [PlanB.Slot]?
    public let reason: String?
}

public struct PlanBReport: Equatable, Sendable {
    public let titles: [UUID: String]
    public let options: [PlanBOption]
    /// One independent witness per event if its time is already known.
    public let known: [PlanBOutcome]
    public let incomplete: Bool
    public let explored: Int
    public var diverges: Bool {
        !incomplete && !known.isEmpty && !options.contains(where: \.shared) && known.allSatisfy { $0.schedule != nil }
    }
    public var heading: String {
        if incomplete { return "Search incomplete" }
        if options.first?.shared == true { return options.first?.prefix.isEmpty == true ? "You can wait" : "Shared start" }
        return diverges ? "No common start" : "No complete plan"
    }
}
