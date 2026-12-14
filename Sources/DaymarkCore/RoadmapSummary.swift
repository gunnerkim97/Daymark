import Foundation

/// The dashboard needs progress and upcoming targets. Preserve the same
/// ordering as RoadmapIndex, without materializing a daily history or a
/// lookup table for every project on every dashboard refresh.
public struct RoadmapSummary: Identifiable, Sendable {
    public var id: UUID { project.id }
    public let project: Project
    public let today: Date
    public private(set) var count = 0
    public private(set) var completed = 0
    public private(set) var unscheduled = 0
    public private(set) var remainingMinutes = 0
    public private(set) var unscheduledMinutes = 0
    public private(set) var keyDates: [RoadmapEntry]
    public private(set) var firstPlanned: WorkItem?
    public var next: RoadmapEntry? { keyDates.first ?? firstPlanned.map(RoadmapEntry.task) }

    public static func make(projects: [Project], tasks: [WorkItem], now: Date = Date(),
                            calendar: Calendar = .current) -> [RoadmapSummary] {
        let today = calendar.startOfDay(for: now)
        var positions = [UUID: Int]()
        var rows = [RoadmapSummary]()
        for group in projects where !group.archived {
            positions[group.id] = rows.count
            rows.append(Self(project: group, today: today,
                             keyDates: (group.milestones ?? []).filter { !$0.isDone }.map(RoadmapEntry.milestone)))
        }
        for item in tasks {
            guard let project = item.projectID, let index = positions[project] else { continue }
            rows[index].add(item)
        }
        for index in rows.indices { rows[index].keyDates.sort(by: RoadmapEntry.byDate) }
        return rows
    }

    private mutating func add(_ item: WorkItem) {
        count += 1
        if item.isDone { completed += 1; return }
        remainingMinutes += item.duration
        if item.deadline != nil { keyDates.append(.deadline(item)) }
        if item.day == nil {
            unscheduled += 1
            unscheduledMinutes += item.duration
        } else if firstPlanned.map({ WorkItem.plannedOrder(item, $0) }) ?? true {
            firstPlanned = item
        }
    }
}
