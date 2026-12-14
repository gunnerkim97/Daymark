import Foundation
import CryptoKit

/// Rebuild a disrupted day from its existing reservations. Only affected,
/// unfinished tasks that *start* on the source day can be moved. A source in the
/// past searches from today. A source in the future never pulls work into today.
public struct Reschedule: Sendable {
    public static let selectionLimit = 96

    public struct Options: Equatable, Sendable {
        public var day: Date
        public var days: Int
        /// First permissible minute of the first search day. Later days use their own hours.
        public var resume: Int?
        public var start: Int
        public var end: Int
        public var gap: Int
        public var skipWeekends: Bool
        /// nil picks disrupted work, protecting blocks that are still in progress.
        /// An explicit empty selection keeps all the original times.
        public var selection: [UUID]?

        public init(day: Date, days: Int = 1, resume: Int? = nil, start: Int = 540, end: Int = 1020,
                    gap: Int = 0, skipWeekends: Bool = false, selection: [UUID]? = nil) {
            self.day = day
            self.days = days
            self.resume = resume
            self.start = start
            self.end = end
            self.gap = gap
            self.skipWeekends = skipWeekends
            self.selection = selection
        }
    }

    public enum Cause: String, Codable, Sendable, CaseIterable {
        case missed, inProgress, interrupted, overlap, outsideHours, onBreak, dependency, late, invalidTime
        public var label: String {
            switch self {
            case .missed: return "Missed"
            case .inProgress: return "Underway"
            case .interrupted: return "Before return"
            case .overlap: return "Overlap"
            case .outsideHours: return "Outside hours"
            case .onBreak: return "During break"
            case .dependency: return "Task order"
            case .late: return "Past deadline"
            case .invalidTime: return "Clock change"
            }
        }
    }

    public struct Row: Identifiable, Sendable {
        public enum State: String, Sendable, Codable {
            /// A new time, original time now fits, no new slot, unchecked, or protected from moves.
            case move, retained, deferred, excluded, protected
        }
        public var id: UUID { original.id }
        public let original: WorkItem
        public let causes: [Cause]
        public let state: State
        public let explanation: String?
        public let change: PlannerChange?
        public var selected: Bool { state != .excluded && state != .protected }
    }

    public let options: Options
    public let firstDay: Date
    public let rows: [Row]
    public let digest: String
    public var changes: [PlannerChange] { rows.compactMap(\.change) }
    public var selectedCount: Int { rows.filter(\.selected).count }
    public var movedMinutes: Int { rows.reduce(0) { $0 + ($1.change?.after.duration ?? 0) } }
    public var deferredCount: Int { rows.filter { $0.state == .deferred }.count }

    public static func preview(_ options: Options, tasks: [WorkItem], projects: [Project] = [],
                               sessions: [FocusSession] = [], workHours: WorkHours? = nil,
                               calendarBlocks: [WorkItem] = [], planner: Planner = Planner(),
                               now: Date = Date(), returnWindows: [ReturnWindow] = []) throws -> Self {
        var options = options
        let calendar = planner.calendar
        let source = calendar.startOfDay(for: options.day)
        options.day = source
        options.selection = options.selection?.sorted { $0.uuidString < $1.uuidString }
        let first = max(source, calendar.startOfDay(for: now))
        let request = PlannerRequest(day: first, now: now, days: options.days, start: options.start,
                                     end: options.end, gap: options.gap, skipWeekends: options.skipWeekends,
                                     includeBacklog: false, workHours: workHours)
        guard request.valid, options.days <= 7, (0...1440).contains(options.resume ?? 0) else {
            throw DaymarkError("Choose valid working hours, a return time and a window of one to seven days.")
        }
        if let minute = options.resume, minute != 1440, planner.date(on: first, minute: minute) == nil {
            throw DaymarkError("The clock skips the chosen return time. Choose another time.")
        }
        guard calendarBlocks.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }) else {
            throw DaymarkError("Calendar availability is incomplete. Refresh the plan.")
        }
        let graph = TaskDependencies(tasks)
        let archived = Set(projects.lazy.filter(\.archived).map(\.id))
        let active = Set(sessions.lazy.filter(\.active).compactMap(\.taskID))
        let context = RescheduleContext(planner: planner, options: options, request: request, graph: graph)
        let blocks = tasks + calendarBlocks
        let candidates = context.candidates(in: blocks, archived: archived, active: active,
                                            visits: Set(returnWindows.flatMap(\.taskIDs)))
        let selected: Set<UUID>
        if let choice = options.selection {
            let IDs = Set(choice)
            guard IDs.count == choice.count, choice.count <= selectionLimit else {
                throw DaymarkError("Choose up to \(selectionLimit) different tasks at a time.")
            }
            guard IDs.isSubset(of: Set(candidates.lazy.filter { $0.lock == nil }.map(\.id))) else {
                throw DaymarkError("A selected block is no longer eligible. Refresh the list and check the selection.")
            }
            selected = IDs
        } else {
            selected = Set(candidates.lazy.filter { $0.lock == nil && !$0.causes.contains(.inProgress) }
                .prefix(selectionLimit).map(\.id))
        }
        let rows = context.arrange(candidates, selected: selected, blocks: blocks)
        let digest = try RescheduleDigest.make(options: options, firstDay: first, hours: request.profile,
                                               rows: rows, zone: calendar.timeZone.identifier)
        return Self(options: options, firstDay: first, rows: rows, digest: digest)
    }
}

/// The clock is recomputed at Apply. It affects this digest through eligibility,
/// the first search day and the exact proposal, never through elapsed seconds.
private struct RescheduleDigest: Encodable {
    struct Item: Encodable {
        let original: WorkItem
        let causes: [Reschedule.Cause]
        let state: Reschedule.Row.State
        let explanation: String?
        let day: Date?
        let minute: Int?
    }
    let source: Date
    let first: Date
    let days: Int
    let resume: Int?
    let start: Int
    let end: Int
    let gap: Int
    let skipWeekends: Bool
    let selection: [UUID]?
    let workHours: WorkHours?
    let timeZone: String
    let items: [Item]

    static func make(options: Reschedule.Options, firstDay: Date, hours: WorkHours?,
                     rows: [Reschedule.Row], zone: String) throws -> String {
        let body = Self(source: options.day, first: firstDay, days: options.days, resume: options.resume,
                        start: options.start, end: options.end, gap: options.gap, skipWeekends: options.skipWeekends,
                        selection: options.selection, workHours: hours, timeZone: zone,
                        items: rows.filter(\.selected).map {
                            Item(original: $0.original, causes: $0.causes, state: $0.state, explanation: $0.explanation,
                                 day: $0.change?.after.day, minute: $0.change?.after.minute)
                        })
        return Data(SHA256.hash(data: try Database.encoder().encode(body))).base64EncodedString()
    }
}
