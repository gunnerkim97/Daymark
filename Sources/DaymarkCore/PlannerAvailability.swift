import Foundation

/// Unstored, sanitized desktop inputs. With selected calendars, a missing day
/// means the calendar has not been checked. nil coverage means Daymark only.
public struct PlannerAvailability: Sendable, Equatable {
    public let covered: Set<Date>?
    let busy: [WorkItem]
    public let start: Int
    public let end: Int
    public let gap: Int

    public init(covered: Set<Date>? = nil, busy: [WorkItem] = [], start: Int = 540, end: Int = 1020, gap: Int = 0) {
        self.covered = covered
        self.busy = busy.map { item in
            var block = WorkItem(title: "Busy")
            block.id = item.id
            block.day = item.day
            block.createdAt = item.createdAt
            block.minute = item.minute
            block.duration = item.duration
            return block
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        self.start = start
        self.end = end
        self.gap = gap
    }

    public func checked(_ date: Date) -> Bool { covered?.contains(date) ?? true }
}
