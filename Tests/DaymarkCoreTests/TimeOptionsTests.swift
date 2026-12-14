import XCTest
@testable import DaymarkCore

final class TimeOptionsTests: XCTestCase {
    private var day: Date { TaskCapture.date("2040-02-13")! }
    private var schedule: PlannerRequest { PlannerRequest(day: day, now: day, days: 2, start: 540, end: 780) }
    private func block(_ start: Int?, minutes: Int) -> WorkItem {
        var item = WorkItem(title: "Illustrate jacket")
        item.day = day
        item.minute = start
        item.duration = minutes
        return item
    }

    func testTimeOptionsReleasesOldBlockAndPreservesMinutePrecision() throws {
        let item = block(610, minutes: 40)
        let review = block(620, minutes: 20)
        let tasks = [item, review, block(nil, minutes: 300)]
        let view = try TimeOptions(task: item, tasks: tasks, request: schedule)
        let first = view.days[0]
        XCTAssertEqual(first.openings.map(\.interval), [540..<620, 640..<780])
        XCTAssertEqual(first.openings.map(\.starts), [540...580, 640...740])
        XCTAssertEqual(view.preferred(on: first, near: 610)?.suggested, 580)
        XCTAssertEqual(view.days[1].openings.first?.suggested, 610)
        for entry in view.days {
            for opening in entry.openings {
                for choice in [opening.starts.lowerBound, opening.suggested, opening.starts.upperBound] {
                    let change = PlannerChange(item, day: entry.id, minute: choice)
                    try Planner().checkOpening(change, tasks: tasks, request: schedule, now: day)
                }
            }
        }
    }

    func testTimeOptionsClipsBothDirectionsForLinkedTasks() throws {
        var item = block(nil, minutes: 27)
        let pre = block(540, minutes: 13)
        item.waitsFor = [pre.id]
        var follow = block(580, minutes: 40)
        follow.waitsFor = [item.id]
        let view = try TimeOptions(task: item, tasks: [pre, follow], request: schedule)
        XCTAssertEqual(view.days.first?.openings.first?.starts, 553...553)
        XCTAssertEqual(view.first?.openings.first?.suggested, 553)
        XCTAssertEqual(view.days[1].status, .dependency)
        var request = schedule
        request.gap = 1
        let tight = try TimeOptions(task: item, tasks: [pre, follow], request: request)
        XCTAssertNil(tight.first)
        let missing = try TimeOptions(task: item, tasks: [follow], request: schedule)
        XCTAssertNotNil(missing.problem)
        XCTAssertNil(missing.first)
    }

    func testTimeOptionsLimitsWithoutMovingAnyWork() throws {
        var item = block(nil, minutes: 45)
        item.deadline = day
        let view = try TimeOptions(task: item, tasks: [block(541, minutes: 207)], request: schedule)
        XCTAssertNil(view.first)
        XCTAssertEqual(view.days[0].status, .tooShort)
        XCTAssertEqual(view.days[0].longest, 32)
        XCTAssertEqual(view.days[1].status, .pastDeadline)
        item.deadline = nil
        try item.setRecurrence(.daily, options: Recurrence(until: day))
        let recurring = try TimeOptions(task: item, tasks: [], request: schedule)
        XCTAssertEqual(recurring.days[1].status, .pastRepeat)
        item.completedAt = day
        XCTAssertThrowsError(try TimeOptions(task: item, tasks: [], request: schedule))
        item.completedAt = nil
        item.duration = Int.max
        XCTAssertThrowsError(try TimeOptions(task: item, tasks: [], request: schedule))
    }

    func testTimeOptionsNeverSuggestsAnElapsedStartOrASkippedHour() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let date = try XCTUnwrap(TaskCapture.date("2025-03-09", calendar: calendar))
        let request = PlannerRequest(day: date, now: date.addingTimeInterval(61), start: 0, end: 225)
        let task = block(nil, minutes: 45)
        let view = try TimeOptions(task: task, tasks: [], request: request, planner: Planner(calendar: calendar))
        XCTAssertEqual(view.days[0].openings.map(\.starts), [2...75, 180...180])
        XCTAssertEqual(view.days[0].openings.map(\.suggested), [15,180])
    }
}
