import XCTest
@testable import DaymarkCore

final class PlanBSearchTests: XCTestCase {
    private let day = TaskCapture.date("2029-06-13")!

    func testThreeMorningWitnesses() throws {
        let plan = PlanB.morning(day: day)
        let report = try PlanBInputs().compare(plan, now: day)
        XCTAssertEqual(report.options.count, 2)
        let shared = report.options[0], partial = report.options[1]
        XCTAssertEqual(shared.prefix.map(\.id), [plan.jobs[0].id])
        XCTAssertEqual(shared.prefix.map(\.start), [540])
        XCTAssertEqual(shared.outcomes.map { $0.schedule?.map(\.start) }, [[540,630], [540,600]])
        XCTAssertEqual(partial.prefix.map(\.id), [plan.jobs[1].id])
        XCTAssertNil(partial.outcomes[0].schedule)
        XCTAssertTrue(partial.outcomes[0].reason?.contains("10:30") == true)
        XCTAssertEqual(partial.outcomes[1].schedule?.map(\.start), [540,600])
        XCTAssertEqual(partial.outcomes[1].schedule?.last?.id, plan.jobs[0].id)
        XCTAssertEqual(report.options.map(\.count), [2,1])
    }

    func testTwoIndividuallyFeasibleMorningsWithoutCommonStartAndRepairs() throws {
        var plan = PlanB.morning(day: day, restricted: true)
        let report = try PlanBInputs().compare(plan, now: day)
        XCTAssertEqual(report.heading, "No common start")
        XCTAssertEqual(report.options.map(\.count), [1,1])
        XCTAssertEqual(report.known.map { $0.schedule?.first?.id }, plan.jobs.map { Optional($0.id) })
        XCTAssertTrue(report.options[0].outcomes[1].reason?.contains("10:00") == true)
        XCTAssertTrue(report.options[1].outcomes[0].reason?.contains("10:30") == true)
        plan.decision = 525
        let early = try PlanBInputs().compare(plan, now: day)
        XCTAssertTrue(early.options.first?.prefix.isEmpty == true)
        XCTAssertTrue(early.options.first?.shared == true)
        plan.decision = 585
        plan.jobs[1].excluded.remove(600)
        XCTAssertTrue(try PlanBInputs().compare(plan, now: day).options.first?.shared == true)
    }

    func testSameFirstActionCannotHideDivergentSecondCommitment() throws {
        var plan = PlanB.morning(day: day, restricted: true)
        plan.start = 510
        plan.jobs.insert(.init("Brief", finishBy: 540), at: 0)
        let report = try PlanBInputs().compare(plan, now: day)
        XCTAssertEqual(report.heading, "No common start")
        XCTAssertEqual(report.options.count, 1)
        XCTAssertEqual(report.options[0].count, 1)
        XCTAssertEqual(report.known.compactMap { $0.schedule?[0].id }, [plan.jobs[0].id, plan.jobs[0].id])
        XCTAssertNotEqual(report.known[0].schedule?[1].id, report.known[1].schedule?[1].id)
    }

    func testCrossingDecisionRemainsCommittedAndEventBufferIsEnforced() throws {
        var plan = PlanB.morning(day: day)
        plan.busy = []
        plan.decision = 555
        plan.jobs = [.init("Interview", minutes: 60, finishBy: 600)]
        var report = try PlanBInputs().compare(plan, now: day)
        XCTAssertEqual(report.options.first?.prefix.first?.end, 600)
        XCTAssertEqual(report.options.first?.count, 2)
        plan.gap = 5
        report = try PlanBInputs().compare(plan, now: day)
        XCTAssertEqual(report.options.first?.count, 1)
        XCTAssertNil(report.options.first?.outcomes.first?.schedule)
        plan.jobs[0].minutes = 55
        XCTAssertTrue(try PlanBInputs().compare(plan, now: day).options.first?.shared == true)
    }

    func testDependenciesShiftsOvernightAndBreaks() throws {
        var plan = PlanB.morning(day: day)
        var first = WorkItem(title: "First"), second = WorkItem(title: "Second")
        second.waitsFor = [first.id]
        plan.jobs = [.init(task: second, finishBy: 660), .init(task: first, finishBy: 660)]
        let inputs = PlanBInputs(tasks: [first, second])
        let report = try inputs.compare(plan, now: day)
        XCTAssertEqual(report.options.map { $0.prefix.first?.id }, [plan.jobs[1].id])
        var after = WorkItem(title: "Dependent")
        after.day = day
        after.minute = 630
        after.waitsFor = [second.id]
        let constrained = try PlanBInputs(tasks: [first, second, after]).compare(plan, now: day)
        XCTAssertTrue(constrained.known.allSatisfy { $0.schedule == nil })
        var hours = WorkHours(start: 480, end: 720)
        hours.exceptions = [.init(date: day, hours: .init(start: 480, end: 720, breaks: [.init(start: 548, end: 550)]))]
        let protected = try PlanBInputs(tasks: [first, second], hours: hours).compare(plan, now: day)
        XCTAssertTrue(protected.options.isEmpty)
        var yesterday = WorkItem(title: "Night watch")
        yesterday.day = Planner().addingDays(-1, to: day)
        yesterday.minute = 1425
        yesterday.duration = 560
        let overnight = try PlanBInputs(tasks: [first, second, yesterday]).compare(plan, now: day)
        XCTAssertTrue(overnight.options.isEmpty)
        first.waitsFor = [yesterday.id]
        yesterday.minute = nil
        XCTAssertThrowsError(try PlanBInputs(tasks: [first, second, yesterday]).compare(plan, now: day))
        first.waitsFor = []
        first.deadline = yesterday.day
        XCTAssertThrowsError(try PlanBInputs(tasks: [first, second]).compare(plan, now: day))
    }

    func testOutsidePrerequisiteAndSuccessorClipOtherwiseOpenTimes() throws {
        var plan = PlanB(title: "Meter visit", day: day)
        plan.end = 720
        plan.alternatives = [660,690]
        var prerequisite = WorkItem(title: "Setup")
        prerequisite.day = day
        prerequisite.minute = 510
        prerequisite.duration = 45
        var linked = WorkItem(title: "Review")
        linked.waitsFor = [prerequisite.id]
        var following = WorkItem(title: "Dependent")
        following.day = day
        following.minute = 600
        following.duration = 15
        following.waitsFor = [linked.id]
        plan.jobs = [.init(task: linked, finishBy: 720)]
        let inputs = PlanBInputs(tasks: [prerequisite, linked, following])
        let report = try inputs.compare(plan, now: day)
        XCTAssertEqual(report.options.compactMap { $0.prefix.first?.start }, [555,570])
        XCTAssertEqual(report.options.map(\.count), [2,2])
        XCTAssertThrowsError(try inputs.compare(plan, now: Planner().date(on: day, minute: 555)!))
        prerequisite.completedAt = Planner().date(on: day, minute: 554)
        let fresh = try PlanBInputs(tasks: [prerequisite, linked, following])
            .compare(plan, now: Planner().date(on: day, minute: 556)!)
        XCTAssertEqual(fresh.options.compactMap { $0.prefix.first?.start }, [570])
    }

    func testFullDayPreservesEveryDistinctFirstStartAndWaiting() throws {
        var plan = PlanB(title: "One hour visit", day: day)
        plan.start = 0
        plan.end = 1440
        plan.decision = 1080
        plan.alternatives = [1080,1170,1260]
        plan.eventDuration = 60
        plan.jobs = (1...6).map { .init("Task \($0)", minutes: 15, finishBy: 1440) }
        let report = try PlanBInputs().compare(plan, now: day)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.options.count, 6 * 72 + 1)
        XCTAssertEqual(Set(report.options.map(\.id)).count, report.options.count)
        XCTAssertTrue(report.options.allSatisfy { $0.shared && $0.prefix.count <= 1 })
        XCTAssertTrue(report.options.last?.prefix.isEmpty == true)
    }

    func testSixTasksThreeOutcomesAndExhaustion() throws {
        var plan = PlanB.morning(day: day)
        plan.end = 750
        plan.alternatives = [600,630,690]
        plan.jobs += (1...4).map { PlanB.Job("Extra \($0)", minutes: 15, finishBy: 750) }
        let report = try PlanBInputs().compare(plan, now: day)
        XCTAssertFalse(report.incomplete)
        XCTAssertEqual(report.options.first?.count, 3)
        XCTAssertEqual(report.options.first?.outcomes.compactMap { $0.schedule?.count }, [6,6,6])
        let limited = try PlanBInputs().compare(plan, now: day, budget: 2)
        XCTAssertTrue(limited.incomplete)
        XCTAssertEqual(limited.heading, "Search incomplete")
        plan.jobs.append(.init("Too many", finishBy: 750))
        XCTAssertThrowsError(try plan.validate())
    }

    func testRepeatedAndSkippedHoursMidnightAndCivilRoundTrip() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let planner = Planner(calendar: calendar)
        for (date, minute) in [("2029-03-11",120), ("2029-11-04",60)] {
            let local = TaskCapture.date(date, calendar: calendar)!
            var plan = PlanB.morning(day: day)
            plan.day = local
            plan.start = 0
            plan.busy = []
            plan.jobs = [.init("Night", minutes: 15, finishBy: 300)]
            let report = try PlanBInputs().compare(plan, planner: planner, now: local)
            XCTAssertFalse(report.options.isEmpty)
            for option in report.options {
                let first = try XCTUnwrap(option.prefix.first)
                XCTAssertTrue(first.end < minute || first.start >= minute + 60)
            }
            plan.decision = minute + 15
            XCTAssertThrowsError(try plan.validate(planner: planner))
        }
        var plan = PlanB.morning(day: day)
        plan.start = 1320
        plan.end = 1440
        plan.decision = 1320
        plan.alternatives = [1320, 1350]
        plan.jobs = [.init("Late", finishBy: 1440)]
        plan.jobs[0].excluded = Set([1320,1335,1350,1365,1380,1395])
        let report = try PlanBInputs().compare(plan, now: day)
        XCTAssertEqual(report.known.compactMap { $0.schedule?.first?.end }, [1440,1440])
        let encoded = try Database.encoder().encode(plan)
        XCTAssertTrue(String(decoding: encoded, as: UTF8.self).contains("2029-06-13"))
        XCTAssertEqual(try Database.decoder().decode(PlanB.self, from: encoded), plan)
    }

    /// Independent reference. Assign each task in input order every possible
    /// quarter-hour, then check *complete* tuples for interval collisions.
    /// No chronological DFS, memo tables, dominance pruning or Planner calls.
    func testAllExactFirstStartsAgainstExhaustiveTinyAssignments() throws {
        for seed in 0..<240 {
            var plan = PlanB(title: "Window \(seed)", day: day)
            plan.end = 645
            plan.decision = 540 + (seed % 9) * 5
            plan.eventDuration = seed % 2 == 0 ? 15 : 20
            plan.alternatives = seed % 3 == 0 ? [585,600,615] : [585,615]
            plan.gap = seed % 5 == 0 ? 3 : 0
            if seed % 4 == 0 { plan.busy = [.init(568, 577)] }
            for index in 0..<(2 + seed % 2) {
                var job = PlanB.Job("Task \(index)", minutes: [10,15,20,30][(seed / (index + 1) + index) % 4],
                                    finishBy: 645 - (seed * 3 + 11 * index) % 28)
                if (seed + index) % 3 != 0 { job.excluded.insert(540 + (seed + 2 * index) % 6 * 15) }
                plan.jobs.append(job)
            }
            let report = try PlanBInputs().compare(plan, now: day)
            try verify(report, plan)
        }
    }

    private typealias Schedule = [PlanB.Slot]
    private func verify(_ report: PlanBReport, _ plan: PlanB) throws {
        var feasible = [Schedule: Set<Int>]()
        var evidence = [Int: Set<Schedule>]()
        func assign(_ slots: Schedule) {
            if slots.count < plan.jobs.count {
                let job = plan.jobs[slots.count]
                for start in stride(from: plan.start, to: plan.end, by: 15) {
                    assign(slots + [.init(id: job.id, start: start, end: start + job.minutes)])
                }
                return
            }
            let sorted = slots.sorted { $0.start < $1.start }
            for (job, slot) in zip(plan.jobs, slots) {
                if slot.end > min(plan.end, job.finishBy) || job.excluded.contains(slot.start) { return }
                for block in plan.busy where slot.start < block.end + plan.gap && slot.end + plan.gap > block.start { return }
            }
            for (a,b) in zip(sorted, sorted.dropFirst()) where a.end + plan.gap > b.start { return }
            let prefix = sorted.filter { $0.start < plan.decision }
            for event in plan.alternatives {
                if slots.contains(where: { $0.start < event + plan.eventDuration + plan.gap && $0.end + plan.gap > event }) { continue }
                feasible[prefix, default: []].insert(event)
                evidence[event, default: []].insert(sorted)
            }
        }
        assign([])
        XCTAssertFalse(report.incomplete)
        var best = [PlanB.Slot?: Int]()
        for (prefix, events) in feasible { best[prefix.first] = max(best[prefix.first] ?? 0, events.count) }
        XCTAssertEqual(report.options.count, best.count, plan.title)
        for option in report.options {
            XCTAssertEqual(option.count, best[option.prefix.first], plan.title)
            let events = Set(option.outcomes.compactMap { $0.schedule == nil ? nil : $0.event })
            XCTAssertEqual(events, feasible[option.prefix], plan.title)
            for outcome in option.outcomes {
                guard let schedule = outcome.schedule else { continue }
                XCTAssertTrue(evidence[outcome.event]?.contains(schedule) == true)
                XCTAssertEqual(schedule.filter { $0.start < plan.decision }, option.prefix)
            }
        }
        for outcome in report.known {
            XCTAssertEqual(outcome.schedule != nil, evidence[outcome.event] != nil, plan.title)
        }
    }
}
