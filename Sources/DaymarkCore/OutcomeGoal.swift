import Foundation

/// A dated outcome can combine leading indicators from daily work and
/// measured results. Keep the original baseline for downward targets too.
public struct OutcomeGoal: Record {
    public static let kind = "outcomeGoal"
    public static let maximumDays = 366
    public static let maxTargets = 6
    public static let limit = 1_000_000_000

    public struct Target: Codable, Equatable, Identifiable, Sendable {
        public enum Source: String, Codable, CaseIterable, Sendable {
            case value, tasks, focus, habit
            public var title: String {
                switch self {
                case .value: return "Manual value"
                case .tasks: return "Completed tasks"
                case .focus: return "Focus minutes"
                case .habit: return "Habit days"
                }
            }
        }
        public let id: UUID
        public var name: String
        public var source: Source
        public var baseline: Int
        public var target: Int
        public var unit: String
        public var projectID: UUID?
        public var tag: String?
        public var habitID: UUID?

        public init(name: String, source: Source = .value, from baseline: Int = 0, to target: Int,
                    unit: String = "", projectID: UUID? = nil, tag: String? = nil, habitID: UUID? = nil) {
            self.id = UUID()
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.source = source
            self.baseline = baseline
            self.target = target
            self.unit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
            self.projectID = projectID
            let text = tag?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.tag = text?.isEmpty == false ? text : nil
            self.habitID = habitID
        }
        public var label: String {
            switch source {
            case .value: return unit
            case .focus: return "min"
            case .tasks: return "tasks"
            case .habit: return "days"
            }
        }
        public func fraction(at amount: Int) -> Double {
            guard target != baseline else { return 0 }
            return min(1, max(0, (Double(amount) - Double(baseline)) / (Double(target) - Double(baseline))))
        }
        public func remaining(at amount: Int) -> Int {
            if target < baseline { return max(0, amount - target) }
            return max(0, target - amount)
        }
    }

    public struct CheckIn: Codable, Equatable, Sendable, Identifiable {
        public enum Outlook: String, Codable, CaseIterable, Sendable {
            case confident, uncertain, blocked
            public var title: String { rawValue.capitalized }
        }
        public struct Value: Codable, Equatable, Sendable {
            public let targetID: UUID
            public let amount: Int
            public init(_ targetID: UUID, _ amount: Int) { self.targetID = targetID; self.amount = amount }
        }
        public let id: UUID
        @RequiredCivilDay public private(set) var day: Date
        public let note: String
        public let outlook: Outlook?
        public let readings: [Value]
        public init(day: Date, note: String = "", outlook: Outlook? = nil, readings: [Value] = []) {
            id = UUID()
            self.day = Calendar.current.startOfDay(for: day)
            self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            self.outlook = outlook
            self.readings = readings
        }
    }

    public let id: UUID
    public var title: String
    public var why: String
    @RequiredCivilDay public private(set) var start: Date
    @RequiredCivilDay public var end: Date
    public var targets: [Target]
    public private(set) var checkIns: [CheckIn]
    public var archived: Bool
    public init(title: String, why: String = "", start: Date, end: Date, targets: [Target]) {
        id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.why = why.trimmingCharacters(in: .whitespacesAndNewlines)
        self.start = Calendar.current.startOfDay(for: start)
        self.end = Calendar.current.startOfDay(for: end)
        self.targets = targets
        self.archived = false
        self.checkIns = []
    }

    public func validate(calendar: Calendar = .current) throws {
        func label(_ value: String, upTo count: Int) -> Bool {
            !value.isEmpty && value.count <= count && value.utf8.count <= count * 12 && !value.contains(where: \.isNewline)
                && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard label(title, upTo: 140), why.count <= 750, why.utf8.count <= 9000 else {
            throw DaymarkError("Give the goal a short title. Keep the reason under 751 characters.")
        }
        guard start <= end, end < Planner(calendar: calendar).addingDays(Self.maximumDays, to: start) else {
            throw DaymarkError("Choose an end date within 366 days, including the start.")
        }
        guard (1...Self.maxTargets).contains(targets.count), Set(targets.map(\.id)).count == targets.count else {
            throw DaymarkError("Choose one to six measures for the goal.")
        }
        for target in targets {
            guard label(target.name, upTo: 90), target.unit.isEmpty || label(target.unit, upTo: 20),
                  (0...Self.limit).contains(target.baseline), (0...Self.limit).contains(target.target),
                  target.target != target.baseline else {
                throw DaymarkError("Give each measure a short name and different starting and target values from zero to one billion.")
            }
            if target.source != .value && (target.baseline != 0 || !target.unit.isEmpty) {
                throw DaymarkError("Automatic measures start at zero and use their own units.")
            }
            if target.source == .habit {
                guard target.habitID != nil, target.target <= 1 + (calendar.dateComponents([.day], from: start, to: end).day ?? 0)
                else { throw DaymarkError("Choose a habit and a number of days that fits the goal period.") }
            } else if target.habitID != nil { throw DaymarkError("Only habit days use a linked habit.") }
            if let tag = target.tag {
                guard target.source == .tasks, label(tag, upTo: 64), !tag.hasPrefix("#") else {
                    throw DaymarkError("Use a single task tag without its number sign.")
                }
            }
            if target.projectID != nil && target.source != .tasks && target.source != .focus {
                throw DaymarkError("Only task and Focus measures can be limited to a project.")
            }
        }
        let allowed = Set(targets.filter { $0.source == .value }.map(\.id))
        guard checkIns.count <= 2000, Set(checkIns.map(\.id)).count == checkIns.count else {
            throw DaymarkError("A goal can hold up to 2,000 distinct check-ins.")
        }
        var previous = start
        for entry in checkIns {
            let ids = Set(entry.readings.map(\.targetID))
            guard previous <= entry.day, entry.day <= end, ids.count == entry.readings.count, ids.isSubset(of: allowed),
                  entry.readings.allSatisfy({ (0...Self.limit).contains($0.amount) }),
                  entry.note.count <= 750, entry.note.utf8.count <= 9000,
                  !entry.note.isEmpty || entry.outlook != nil || !entry.readings.isEmpty else {
                throw DaymarkError("Check the dates, manual values and notes in this goal’s history.")
            }
            previous = entry.day
        }
    }

    public func checkingIn(_ entry: CheckIn, now: Date = Date()) throws -> Self {
        guard !archived, entry.day <= now else { throw DaymarkError("Choose a date up to today on an active goal.") }
        var value = self
        let position = checkIns.firstIndex { $0.day > entry.day } ?? checkIns.count
        value.checkIns.insert(entry, at: position)
        try value.validate()
        return value
    }

    public func deletingCheckIn(_ id: UUID) throws -> Self {
        guard checkIns.contains(where: { $0.id == id }) else { throw DaymarkError("Check-in no longer available.") }
        var value = self
        value.checkIns.removeAll { $0.id == id }
        try value.validate()
        return value
    }
}

public struct GoalService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }
    public func replace(_ before: OutcomeGoal?, with after: OutcomeGoal?) throws {
        guard let id = before?.id ?? after?.id, before == nil || after == nil || before?.id == after?.id else {
            throw DaymarkError("Choose one goal.")
        }
        try after?.validate()
        try database.transaction {
            guard try database.get(OutcomeGoal.self, id: id) == before else {
                throw DaymarkError("This goal changed. Review the current version first.")
            }
            if let after { try database.save(after) }
            else { try database.delete(OutcomeGoal.self, id: id) }
        }
    }
}
