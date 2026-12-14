import XCTest
@testable import DaymarkCore

final class PaperPlanTests: XCTestCase {
    private var today: Date { TaskCapture.date("2026-12-14")! }
    private var tomorrow: Date { Planner().addingDays(1, to: today) }
    private func task(_ title: String = "Send proof") -> WorkItem {
        var work = WorkItem(title: title)
        work.day = today
        work.minute = 510
        work.duration = 45
        work.notes = "NEVER PART OF A PRINTED PLAN"
        return work
    }

    func testDueAndScheduledAreIndependentWithoutDoubleCountingOneDay() throws {
        var work = task()
        work.deadline = tomorrow
        var day = task("Second")
        day.minute = 730
        day.deadline = today
        let days = PaperPlan(first: today, count: 2, tasks: [day, work], plans: []).days
        XCTAssertEqual(days[0].agenda.map(\.title), ["Send proof", "Second"])
        XCTAssertEqual(days[0].minutes, 90)
        XCTAssertEqual(days[0].due, 1)
        XCTAssertEqual(days[1].minutes, 0)
        XCTAssertEqual(days[1].due, 1)
        XCTAssertNil(days[1].agenda.first?.minute)
        XCTAssertEqual(days[1].agenda.first?.planned, false)
    }

    func testPersonalFieldsNeverSurviveHiddenTitles() throws {
        let work = task()
        var plan = BriefPlan(day: today)
        plan.intention = "Secret"
        plan.taskIDs = [work.id]
        var settings = PaperPlan.Options()
        settings.hideTitles = true
        let days = PaperPlan(first: today, count: 9, tasks: [work], plans: [plan], options: settings).days
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days[0].intention, "")
        XCTAssertEqual(days[0].priorities.first?.title, "")
        XCTAssertEqual(days[0].agenda.first?.title, "")
        XCTAssertEqual(days[0].agenda.first?.minute, 510)
        settings.excluded = [work.id]
        let visible = PaperPlan(first: today, count: 0, tasks: [work], plans: [plan], options: settings).days
        XCTAssertEqual(visible.count, 1)
        XCTAssertTrue(visible[0].agenda.isEmpty)
        XCTAssertTrue(visible[0].priorities.isEmpty)
    }

    func testCompletedAndUnscheduledPriorityControls() throws {
        var work = task()
        work.completedAt = today
        work.deadline = today
        var next = task("Walk")
        next.day = tomorrow
        var plan = BriefPlan(day: today)
        plan.taskIDs = [next.id, work.id]
        var options = PaperPlan.Options()
        let first = PaperPlan(first: today, count: 1, tasks: [work, next], plans: [plan], options: options).days[0]
        XCTAssertTrue(first.agenda.isEmpty)
        XCTAssertEqual(first.priorities.map(\.title), ["Walk"])
        XCTAssertNil(first.priorities[0].minute)
        options.completed = true
        options.tasks = false
        options.priorities = false
        let onlyDue = PaperPlan(first: today, count: 1, tasks: [work, next], plans: [plan], options: options).days[0]
        XCTAssertTrue(onlyDue.priorities.isEmpty)
        XCTAssertNil(onlyDue.agenda.first?.minute)
        XCTAssertTrue(onlyDue.agenda.first?.completed == true)
        XCTAssertEqual(onlyDue.minutes, 0)
        options.deadlines = false
        XCTAssertTrue(PaperPlan(first: today, count: 1, tasks: [work, next], plans: [plan], options: options).days[0].agenda.isEmpty)
    }
}
