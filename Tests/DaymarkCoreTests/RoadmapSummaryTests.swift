import XCTest
@testable import DaymarkCore

final class RoadmapSummaryTests: XCTestCase {
    func testWidgetAndTimelineStayAligned() {
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        var groups = (1...8).map { Project(name: "P\($0)") }
        groups[0].archived = true
        var items = [WorkItem]()
        for i in 0..<390 {
            var t = WorkItem(title: "Task \(i)")
            t.duration = i % 30 + 20
            if i % 5 != 0 { t.projectID = groups[i % 7].id }
            if i % 3 != 0 { t.day = calendar.date(byAdding: .day, value: i % 7 - 4, to: today) }
            if i % 6 == 0 { t.deadline = calendar.date(byAdding: .day, value: 3, to: today) }
            if i % 9 < 3 { t.completedAt = now }
            items.append(t)
        }
        groups[4].milestones = [RoadmapMilestone(title: "Publish", day: today)]
        let details = RoadmapIndex(projects: groups, tasks: items, now: now).projects
        let summary = RoadmapSummary.make(projects: groups, tasks: items, now: now)
        XCTAssertEqual(summary.map(\.id), details.map(\.id))
        for (widget, row) in zip(summary, details) {
            XCTAssertEqual(widget.remainingMinutes, row.remainingMinutes)
            XCTAssertEqual(widget.unscheduledMinutes, row.unscheduledMinutes)
            XCTAssertEqual(widget.unscheduled, row.unscheduled.count)
            XCTAssertEqual(widget.completed, row.completed.count)
            XCTAssertEqual(widget.count, row.tasks.count)
            XCTAssertEqual(widget.keyDates.map(\.id), row.keyDates.map(\.id))
            XCTAssertEqual(widget.firstPlanned?.id, row.scheduled.first?.id)
        }
    }
}
