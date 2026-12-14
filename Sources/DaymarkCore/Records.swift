import Foundation

public protocol Record: Codable, Identifiable, Equatable, Sendable where ID == UUID {
    static var kind: String { get }
}

public struct Step: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var title: String
    public var isDone = false
    public init(title: String) { self.title = title }
}

public enum Repetition: String, Codable, CaseIterable, Sendable {
    case never, daily, weekdays, weekly, monthly, yearly

    public func next(after date: Date, calendar: Calendar = .current) -> Date? {
        let day = calendar.startOfDay(for: date)
        switch self {
        case .never: return nil
        case .daily: return calendar.date(byAdding: .day, value: 1, to: day)
        case .weekdays:
            for i in 1...7 {
                if let d = calendar.date(byAdding: .day, value: i, to: day), !calendar.isDateInWeekend(d) { return d }
            }
            return nil
        case .weekly: return calendar.date(byAdding: .day, value: 7, to: day)
        case .monthly: return calendar.date(byAdding: .month, value: 1, to: day)
        case .yearly: return calendar.date(byAdding: .year, value: 1, to: day)
        }
    }
}

public struct WorkItem: Record {
    public static let kind = "task"
    public var id = UUID()
    public var title: String
    public var notes = ""
    public var projectID: UUID?
    public var tags: [String] = []
    @CivilDay public var day: Date?
    public var minute: Int?
    public var duration = 30
    @CivilDay public var deadline: Date?
    public var priority = 0
    public var steps: [Step] = []
    public var completedAt: Date?
    public var createdAt = Date()
    public var repetition: Repetition = .never
    public var nextID: UUID?
    /// Optional so packages and archives created before task links remain readable.
    public var prerequisites: [UUID]?
    public var part: TaskPart?
    public var waitsFor: [UUID] {
        get { prerequisites ?? [] }
        set { prerequisites = newValue.isEmpty ? nil : newValue }
    }
    public var reminder: Int?
    public var isDone: Bool { completedAt != nil }
    public var start: Date? {
        guard let day, let minute else { return nil }
        return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
    }
    public init(title: String) { self.title = title }
    public func belongs(to date: Date, calendar: Calendar = .current) -> Bool {
        day.map { calendar.isDate($0, inSameDayAs: date) } ?? false
    }
    public func isOverdue(asOf date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !isDone else { return false }
        let start = calendar.startOfDay(for: date)
        return (deadline ?? .distantFuture) < start || (day ?? .distantFuture) < start
    }

    public static func plannedOrder(_ lhs: WorkItem, _ rhs: WorkItem) -> Bool {
        if lhs.isDone != rhs.isDone { return !lhs.isDone }
        if lhs.day != rhs.day {
            return (lhs.day ?? .distantFuture) < (rhs.day ?? .distantFuture)
        }
        if lhs.minute != rhs.minute { return (lhs.minute ?? 1440) < (rhs.minute ?? 1440) }
        if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
        if lhs.deadline != rhs.deadline { return (lhs.deadline ?? .distantFuture) < (rhs.deadline ?? .distantFuture) }
        return lhs.createdAt < rhs.createdAt
    }
}

public struct Project: Record {
    public static let kind = "project"
    public var id = UUID()
    public var name: String
    public var tint = "blue"
    public var details = ""
    public var archived = false
    public var milestones: [RoadmapMilestone]?
    public var sourceRunID: UUID?
    public var createdAt = Date()
    public init(name: String) { self.name = name }
}

public struct Note: Record {
    public static let kind = "note"
    public var id = UUID()
    public var title: String
    public var body: String { didSet { if oldValue != body { digest = nil; meeting = nil } } }
    public var digest: NoteDigest?
    public var meeting: MeetingRecord?
    public var sourceURL: String?
    public var taskID: UUID?
    public var links: [UUID] = []
    public var tags: [String] = []
    public var origin = "Personal"
    public var createdAt = Date()
    public var updatedAt = Date()
    public init(title: String, body: String = "") { self.title = title; self.body = body }
}

public struct DaymarkError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
