import Foundation

/// Deterministic, local recommendations for a small surface. Time blocks that
/// cross midnight are still visible. Missed blocks stay available for review.
public struct TodayAgenda: Sendable {
    public enum Timing: String, Sendable { case now, next, due, flexible, earlier }
    public struct Entry: Identifiable, Sendable {
        public var id: UUID { task.id }
        public let task: WorkItem
        public let timing: Timing
        public let start: Int?
        public let overlaps: Bool
    }
    public let agenda: [Entry]
    public let completed: Int
    public let planned: Int
    public let unscheduled: Int
    public let remainingMinutes: Int
    public let nextStart: Int?

    public init(tasks: [WorkItem], now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let day = Planner(calendar: calendar).day(today, tasks: tasks)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? .distantFuture
        let plannedTasks = tasks.filter { $0.day.map { today <= $0 && $0 < tomorrow } ?? false }
        planned = plannedTasks.count
        completed = plannedTasks.filter(\.isDone).count
        remainingMinutes = plannedTasks.reduce(0) { $0 + ($1.isDone ? 0 : $1.duration) }
        unscheduled = tasks.filter { $0.day == nil && !$0.isDone }.count
        let open = day.blocks.filter { !$0.item.isDone }
        let current = open.filter { $0.start <= minute && minute < $0.end }
        let next = open.filter { $0.start > minute }
        nextStart = next.first?.start
        let earlier = open.filter { $0.end <= minute }
        var result = [Entry]()
        var seen = Set<UUID>()
        func append(_ task: WorkItem, _ timing: Timing, _ block: PlannerBlock? = nil) {
            guard seen.insert(task.id).inserted else { return }
            result.append(Entry(task: task, timing: timing, start: block?.start, overlaps: block?.hasConflict ?? false))
        }
        for block in current { append(block.item, .now, block) }
        if let first = next.first { append(first.item, .next, first) }
        let timed = Set(open.map(\.id))
        for task in day.due where !timed.contains(task.id) { append(task, .due) }
        for task in day.flexible { append(task, .flexible) }
        for block in next.dropFirst() { append(block.item, .next, block) }
        for block in earlier { append(block.item, .earlier, block) }
        agenda = result
    }
}
