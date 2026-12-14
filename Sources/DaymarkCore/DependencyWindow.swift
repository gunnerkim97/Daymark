import Foundation

/// The planner works in civil minutes. Keep an end at 01:00 tomorrow distinct
/// from 01:00 today, including when the night has 23 or 25 hours.
struct DependencyWindow {
    struct Point: Comparable {
        let day: Date
        let minute: Int

        static func < (lhs: Point, rhs: Point) -> Bool {
            return lhs.day == rhs.day ? lhs.minute < rhs.minute : lhs.day < rhs.day
        }
    }

    var earliest: Point?
    var latest: Point?
    var problem: String?
    var conflict: String?

    func clipped(_ interval: Range<Int>, on day: Date) -> Range<Int>? {
        var low = interval.lowerBound, high = interval.upperBound
        if let earliest {
            if earliest.day > day { return nil }
            if earliest.day == day { low = max(low, earliest.minute) }
        }
        if let latest {
            if latest.day < day { return nil }
            if latest.day == day { high = min(high, latest.minute) }
        }
        return low < high ? low..<high : nil
    }
}

extension TaskDependencies {
    func window(for task: WorkItem, planner: Planner, assignments: [UUID: WorkItem] = [:],
                now: Date? = nil) -> DependencyWindow {
        typealias Point = DependencyWindow.Point
        func start(of item: WorkItem) -> Point? {
            guard let day = item.day, let minute = item.minute else { return nil }
            return Point(day: planner.calendar.startOfDay(for: day), minute: minute)
        }
        func end(of item: WorkItem) -> Point? {
            guard let start = start(of: item) else { return nil }
            let finish = start.minute + item.duration
            return Point(day: finish >= 1440 ? planner.addingDays(1, to: start.day) : start.day,
                         minute: finish % 1440)
        }

        var bounds = DependencyWindow()
        guard !task.isDone else { return bounds }
        for id in task.waitsFor {
            guard let other = assignments[id] ?? items[id] else {
                bounds.problem = "A prerequisite is missing. Review the links in task details."
                return bounds
            }
            if other.isDone { continue }
            guard let finish = end(of: other) else {
                bounds.problem = "Schedule or complete “\(other.title)” first."
                return bounds
            }
            if let now, finish <= Point(day: planner.calendar.startOfDay(for: now), minute: planner.minute(of: now)) {
                bounds.problem = "The block for “\(other.title)” has passed. Complete or reschedule it first."
                return bounds
            }
            if bounds.earliest.map({ $0 < finish }) ?? true { bounds.earliest = finish }
            if let beginning = start(of: task), beginning < finish {
                bounds.conflict = "This starts before “\(other.title)” finishes."
            }
        }
        for other in unlocks(task.id) where !other.isDone {
            guard let next = start(of: assignments[other.id] ?? other) else { continue }
            if bounds.latest.map({ $0 > next }) ?? true { bounds.latest = next }
            if let finish = end(of: task), finish > next {
                bounds.conflict = "“\(other.title)” needs this task to finish first."
            } else if start(of: task) == nil, task.day.map({ $0 > next.day }) == true {
                bounds.conflict = "“\(other.title)” is scheduled before this task."
            }
        }
        return bounds
    }

    func checkTime(_ task: WorkItem, planner: Planner, now: Date? = nil) throws {
        guard let _ = task.minute else { return }
        let bounds = window(for: task, planner: planner, now: now)
        if let warning = bounds.problem ?? bounds.conflict { throw DaymarkError(warning) }
    }
}
