import Foundation

public enum RoutineAction: String, Codable, Sendable, CaseIterable {
    case dayPlan, wrapUp, feed, githubStars, agent

    public var title: String {
        switch self {
        case .dayPlan: return "Morning plan"
        case .wrapUp: return "Daily wrap-up"
        case .feed: return "RSS or Atom"
        case .githubStars: return "GitHub stars"
        case .agent: return "Agent prompt"
        }
    }

    public var detail: String {
        switch self {
        case .dayPlan: return "Collect today’s schedule, deadlines and overdue tasks in a Library note."
        case .wrapUp: return "Review completed work, open tasks and tomorrow’s plan in a Library note."
        case .feed: return "Combine public news and research feeds. Save the headlines that match your interests."
        case .githubStars: return "Follow public stars across profiles. Choose languages and topics to keep."
        case .agent: return "Send a recurring request to a saved connection. Results and usage appear in Agents."
        }
    }
}

public enum RoutineStatus: String, Codable, Sendable {
    case ready, running, succeeded, failed, partial
    public var needsAttention: Bool { self == .failed || self == .partial }
}

public struct Routine: Record {
    public static let kind = "routine"
    public var id = UUID()
    public var title: String
    public var action: RoutineAction
    public var schedule: RoutineSchedule
    public var enabled = true
    public var timeZoneID = TimeZone.current.identifier
    public var source = ""
    public var additionalSources: [String]?
    public var feedRule: RoutineFeedRule?
    public var prompt = ""
    public var taskID: UUID?
    public var profileID: UUID?
    public internal(set) var nextRun: Date?
    public internal(set) var lastRun: Date?
    public internal(set) var status = RoutineStatus.ready
    public internal(set) var summary = ""
    public internal(set) var latestRunID: UUID?
    // Keep the primary feed's identifiers readable by earlier single-source versions.
    var knownEntries: [String] = []
    var sourceMemory: [String: [String]]?
    var linkMemory: [String]?
    var profileSignature: String?

    public init(title: String, action: RoutineAction, schedule: RoutineSchedule) {
        self.title = title
        self.action = action
        self.schedule = schedule
    }

    func sameConfiguration(as original: Routine) -> Bool {
        id == original.id && action == original.action && title == original.title &&
            enabled == original.enabled && schedule == original.schedule && timeZoneID == original.timeZoneID &&
            sources == original.sources && feedRule == original.feedRule && prompt == original.prompt &&
            taskID == original.taskID && profileID == original.profileID && profileSignature == original.profileSignature
    }

    public var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        return value
    }

    public func next(after date: Date) throws -> Date {
        guard TimeZone(identifier: timeZoneID) != nil else { throw DaymarkError("Choose a valid time zone.") }
        return try schedule.next(after: date, calendar: calendar)
    }
}

public struct RoutineRun: Record {
    public static let kind = "routineRun"
    public var id = UUID()
    public let routineID: UUID
    public let startedAt: Date
    public let scheduled: Bool
    public internal(set) var status = RoutineStatus.running
    public internal(set) var summary = "Running"
    public internal(set) var finishedAt: Date?
    public internal(set) var noteID: UUID?
    public internal(set) var agentRunID: UUID?
    public internal(set) var entryCount = 0
    public internal(set) var sourceReports: [RoutineSourceReport]?
    let ownerProcessID: Int32

    public init(routineID: UUID, startedAt: Date, scheduled: Bool) {
        self.routineID = routineID
        self.startedAt = startedAt
        self.scheduled = scheduled
        self.ownerProcessID = ProcessInfo.processInfo.processIdentifier
    }
}
