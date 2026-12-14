import Foundation

/// A task's visible portion on one civil day. The end is exclusive, and 1440 means midnight.
public struct PlannerBlock: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID { item.id }
    public let item: WorkItem
    public let start: Int
    public let end: Int
    public let continuesFromYesterday: Bool
    public let continuesTomorrow: Bool
    public let isLate: Bool
    public fileprivate(set) var hasConflict = false
}

/// A group of blocks whose visual bounds touch. A short task can need more room on
/// screen than its elapsed time. Such a layout collision is not a schedule conflict.
public struct PlannerCluster: Identifiable, Equatable, Sendable {
    public var id: UUID { entries[0].id }
    public struct Entry: Identifiable, Equatable, Sendable {
        public var id: UUID { block.id }
        public let block: PlannerBlock
        public let lane: Int
    }
    public let entries: [Entry]
    public let lanes: Int
    public var start: Int { entries[0].block.start }
    public let end: Int
}

public struct PlannerDay: Identifiable, Codable, Equatable, Sendable {
    public var id: Date { date }
    public let date: Date
    public let blocks: [PlannerBlock]
    /// Open tasks assigned to this day without a clock time.
    public let flexible: [WorkItem]
    /// Open tasks whose inclusive deadline is this day, regardless of scheduling.
    public let due: [WorkItem]
    /// Minutes with at least one block, counting overlaps just once.
    public let bookedMinutes: Int
    /// Minutes with at least two blocks, counting even a triple booking just once.
    public let conflictMinutes: Int

    public func freeSlots(in hours: Range<Int>, gap: Int = 0) -> [Range<Int>] {
        let padding = min(1440, max(0, gap))
        var cursor = max(0, hours.lowerBound)
        let end = min(1440, hours.upperBound)
        var slots = [Range<Int>]()
        for block in blocks {
            guard cursor < end else { break }
            let stop = min(end, block.start - padding)
            if stop > cursor { slots.append(cursor..<stop) }
            cursor = max(cursor, block.end + padding)
        }
        if cursor < end { slots.append(cursor..<end) }
        return slots
    }

    public func clusters(minimumMinutes: Int = 0) -> [PlannerCluster] {
        var groups: [PlannerCluster] = []
        var entries: [PlannerCluster.Entry] = []
        var laneEnds: [Int] = []
        var groupEnd = 0
        for block in blocks {
            if block.start >= groupEnd, !entries.isEmpty {
                groups.append(.init(entries: entries, lanes: laneEnds.count, end: groupEnd))
                entries.removeAll(keepingCapacity: true)
                laneEnds.removeAll(keepingCapacity: true)
            }
            let end = max(block.end, block.start + min(1440, max(minimumMinutes, 0)))
            let lane = laneEnds.firstIndex { $0 <= block.start } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(end) } else { laneEnds[lane] = end }
            entries.append(.init(block: block, lane: lane))
            groupEnd = max(groupEnd, end)
        }
        if !entries.isEmpty { groups.append(.init(entries: entries, lanes: laneEnds.count, end: groupEnd)) }
        return groups
    }
}

public struct Planner: Sendable {
    public let calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public func addingDays(_ offset: Int, to date: Date) -> Date {
        let anchor = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: offset, to: anchor).map(calendar.startOfDay(for:)) ?? anchor
    }

    public func weekStart(containing date: Date) -> Date {
        let offset = (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
        return addingDays(-offset, to: date)
    }

    /// Whole weeks only. A month beginning on the first weekday has no extra leading row.
    public func monthGrid(containing date: Date) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return [] }
        let first = weekStart(containing: month.start)
        let last = weekStart(containing: addingDays(-1, to: month.end))
        let count = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 7
        return (0..<count).map { addingDays($0, to: first) }
    }

    public func minute(of date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The task model stores civil clock minutes, not seconds since the start of a day.
    /// A time skipped by daylight saving returns nil. Repeated times use their first occurrence.
    public func date(on day: Date, minute: Int) -> Date? {
        guard (0..<1440).contains(minute),
              let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day,
                                       matchingPolicy: .strict, repeatedTimePolicy: .first),
              calendar.isDate(date, inSameDayAs: day), self.minute(of: date) == minute else { return nil }
        return date
    }

    public func day(_ date: Date, tasks: [WorkItem]) -> PlannerDay {
        days(starting: date, count: 1, tasks: tasks)[0]
    }

    /// One pass over the workspace even for the month grid. Include overnight continuations.
    public func days(starting date: Date, count: Int, tasks: [WorkItem]) -> [PlannerDay] {
        guard count > 0 else { return [] }
        let dates = (0..<count).map { addingDays($0, to: date) }
        let first = dates[0], end = addingDays(count, to: first)
        let lowerBound = addingDays(-1, to: first)
        var blocks: [Date: [PlannerBlock]] = [:]
        var flexible: [Date: [WorkItem]] = [:]
        var due: [Date: [WorkItem]] = [:]
        for item in tasks {
            if let deadline = item.deadline, !item.isDone, deadline >= first, deadline < end {
                due[calendar.startOfDay(for: deadline), default: []].append(item)
            }
            guard let day = item.day, day >= lowerBound, day < end else { continue }
            let date = calendar.startOfDay(for: day)
            guard let start = item.minute, (0..<1440).contains(start) else {
                if !item.isDone { flexible[date, default: []].append(item) }
                continue
            }
            let finish = start + max(1, min(1440, item.duration))
            let late = isLate(item)
            if date >= first {
                blocks[date, default: []].append(.init(item: item, start: start, end: min(finish, 1440),
                    continuesFromYesterday: false, continuesTomorrow: finish > 1440, isLate: late))
            }
            if finish > 1440 {
                let next = addingDays(1, to: date)
                blocks[next, default: []].append(.init(item: item, start: 0, end: finish - 1440,
                    continuesFromYesterday: true, continuesTomorrow: false, isLate: late))
            }
        }
        return dates.map { date in
            var items = (blocks[date] ?? []).sorted { lhs, rhs in
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                if lhs.end != rhs.end { return lhs.end > rhs.end }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            // Two farthest-reaching end points are enough to maintain the union of
            // booked time and the union of double-booked time for start-sorted blocks.
            var furthest = 0, second = 0, booked = 0, overlap = 0
            for index in items.indices {
                let item = items[index]
                let meetsNext = index + 1 < items.count && items[index + 1].start < item.end
                items[index].hasConflict = item.start < furthest || meetsNext
                booked += max(0, item.end - max(furthest, item.start))
                let twice = min(furthest, item.end)
                overlap += max(0, twice - max(second, item.start))
                second = max(second, twice)
                furthest = max(furthest, item.end)
            }
            return PlannerDay(date: date, blocks: items, flexible: (flexible[date] ?? []).sorted(by: Self.order),
                              due: (due[date] ?? []).sorted(by: Self.order), bookedMinutes: booked,
                              conflictMinutes: overlap)
        }
    }

    public func isLate(_ item: WorkItem) -> Bool {
        guard let deadline = item.deadline, let day = item.day else { return false }
        let last = calendar.startOfDay(for: deadline)
        let date = calendar.startOfDay(for: day)
        if date != last { return date > last }
        return (item.minute ?? 0) > 1440 - max(1, min(1440, item.duration))
    }

    /// Earlier deadlines, explicitly dated tasks, higher priority, earlier day, then age.
    public static func order(_ lhs: WorkItem, _ rhs: WorkItem) -> Bool {
        if lhs.deadline != rhs.deadline { return (lhs.deadline ?? .distantFuture) < (rhs.deadline ?? .distantFuture) }
        if (lhs.day == nil) != (rhs.day == nil) { return lhs.day != nil }
        if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
        if let left = lhs.day, let right = rhs.day, left != right { return left < right }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
