import XCTest
@testable import DaymarkCore

final class GoalTests: XCTestCase {
    private var first: Date { TaskCapture.date("2027-03-11")! }
    private func day(_ n: Int) -> Date { Planner().addingDays(n, to: first) }
    private func workspace() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("goal.sqlite"))
    }

    func testManualReadingCanDecreaseAndOutlookStaysSeparate() throws {
        let metric = OutcomeGoal.Target(name: "Days to deliver", from: 10, to: 2, unit: "days")
        var goal = OutcomeGoal(title: "Ship sooner", start: first, end: day(9), targets: [metric])
        goal = try goal.checkingIn(.init(day: day(2), outlook: .blocked, readings: [.init(metric.id, 7)]), now: day(4))
        goal = try goal.checkingIn(.init(day: day(2), readings: [.init(metric.id, 6)]), now: day(4))
        goal = try goal.checkingIn(.init(day: day(1), note: "Earlier", readings: [.init(metric.id, 9)]), now: day(4))
        let progress = GoalProgress(goal, now: day(4))
        XCTAssertEqual(progress.series.map(\.fraction), [0,0.125,0.5,0.5,0.5])
        XCTAssertEqual(progress.outlook, .blocked)
        XCTAssertEqual(progress.period, 10)
        XCTAssertEqual(progress.state, .ahead)
        XCTAssertEqual(progress.daysLeft, 6)
        XCTAssertEqual(progress.readings.first?.remaining, 4)
        XCTAssertEqual(progress.readings.first?.pace(daysLeft: progress.daysLeft)?.amount, 4)
        XCTAssertEqual(GoalProgress(goal, now: day(8)).state, .behind)
        XCTAssertEqual(GoalProgress(goal, now: day(10)).state, .ended)
        XCTAssertEqual(GoalProgress(goal, now: day(10)).series.count, 10)
        XCTAssertEqual(GoalProgress(goal, now: day(-1)).state, .upcoming)
        goal = try goal.checkingIn(.init(day: day(9), readings: [.init(metric.id, 1)]), now: day(10))
        XCTAssertEqual(GoalProgress(goal, now: day(10)).state, .achieved)
    }

    func testTaskAndFocusInputsFilterByProjectAndTag() throws {
        let project = Project(name: "Journal")
        let a = OutcomeGoal.Target(name: "Articles", source: .tasks, to: 2, projectID: project.id, tag: "Print")
        let b = OutcomeGoal.Target(name: "Writing", source: .focus, to: 1, projectID: project.id)
        let goal = OutcomeGoal(title: "Publish", start: first, end: day(6), targets: [a,b])
        var work = WorkItem(title: "Draft")
        work.tags = ["PRINT", "print"]
        work.completedAt = day(1)
        work.projectID = project.id
        var unrelated = WorkItem(title: "Another")
        unrelated.tags = ["print"]
        unrelated.completedAt = day(1)
        var other = WorkItem(title: "Something else")
        other.projectID = project.id
        other.completedAt = day(2)
        let sessions = [work, work, unrelated].enumerated().map { offset, task -> FocusSession in
            let begin = day(offset)
            var value = FocusSession(task: task, minutes: 10, now: begin)
            value.finish(at: begin.addingTimeInterval(40))
            return value
        }
        let all = GoalProgress(goal, now: day(3), tasks: [work,other,unrelated], sessions: sessions, projects: [project])
        XCTAssertEqual(all.readings[0].events.map(\.id), [work.id])
        XCTAssertEqual(all.readings[1].values, [0,1,1,1])
        XCTAssertEqual(all.readings[1].events.map(\.id), Array(sessions.prefix(2)).map(\.id))
        XCTAssertEqual(all.ratio, 0.75)
        XCTAssertEqual(all.reached, 1)
        XCTAssertNil(GoalProgress(goal, now: day(3), tasks: nil, sessions: sessions, projects: [project]).ratio)
        XCTAssertEqual(GoalProgress(goal, now: day(3), tasks: [work], projects: []).state, .unavailable)
    }

    func testHabitEvidenceEndsOnTheTargetDate() throws {
        var habit = Habit(title: "Study", goal: .init(from: day(-1)))
        for date in [-1,0,2,5] { habit = try habit.recording(day: day(date), amount: 1, now: day(6)) }
        let metric = OutcomeGoal.Target(name: "Read", source: .habit, to: 3, habitID: habit.id)
        let goal = OutcomeGoal(title: "Learn", start: first, end: day(3), targets: [metric])
        let value = GoalProgress(goal, now: day(90), habits: [habit])
        XCTAssertEqual(value.readings[0].events.map(\.day), [first, day(2)])
        XCTAssertEqual(value.readings[0].values, [1,1,2,2])
        XCTAssertEqual(value.state, .ended)
        XCTAssertNil(GoalProgress(goal, now: day(90), habits: nil).ratio)
        XCTAssertNil(GoalProgress(goal, now: day(90), habits: []).ratio)
    }

    func testGuardedWritesAndBothRecoveryPaths() throws {
        let db = try workspace()
        let other = try Database(url: db.url)
        let service = GoalService(database: db)
        let value = OutcomeGoal.Target(name: "Readers", to: 500)
        let goal = OutcomeGoal(title: "Grow", start: first, end: day(30), targets: [value])
        try service.replace(nil, with: goal)
        let next = try goal.checkingIn(.init(day: day(10), note: "Launch", readings: [.init(value.id, 200)]), now: day(11))
        try GoalService(database: other).replace(goal, with: next)
        XCTAssertThrowsError(try service.replace(goal, with: nil))
        let copy = try workspace()
        let data = try ArchiveIO.workspace(in: db).data()
        try ArchiveIO.preview(data, format: .json, in: copy).merge(sections: [.goals])
        XCTAssertEqual(try copy.get(OutcomeGoal.self, id: goal.id), next)
        let url = db.url.deletingLastPathComponent().appendingPathComponent("backup.sqlite")
        _ = try BackupFiles.save(from: db, to: url)
        let destination = try workspace()
        try ArchiveIO.preview(Data(contentsOf: url), format: .sqlite, in: destination).merge()
        XCTAssertEqual(try destination.get(OutcomeGoal.self, id: goal.id), next)
        try service.replace(next, with: goal)
        XCTAssertEqual(try other.get(OutcomeGoal.self, id: goal.id), goal)
    }

    func testMalformedGoalsDoNotGetSaved() throws {
        let metric = OutcomeGoal.Target(name: "Readers", to: 100)
        let goal = OutcomeGoal(title: "Grow", start: first, end: day(4), targets: [metric])
        XCTAssertThrowsError(try OutcomeGoal(title: "Test", start: first, end: day(366), targets: [metric]).validate())
        XCTAssertThrowsError(try OutcomeGoal(title: "Test", start: first, end: day(1), targets: [metric,metric]).validate())
        XCTAssertThrowsError(try goal.checkingIn(.init(day: first, readings: [.init(UUID(), 2)]), now: first))
        XCTAssertThrowsError(try goal.checkingIn(.init(day: day(1), note: "Future"), now: first))
        XCTAssertThrowsError(try goal.checkingIn(.init(day: day(5), note: "Late"), now: day(6)))
        XCTAssertThrowsError(try goal.checkingIn(.init(day: first), now: first))
    }
}
