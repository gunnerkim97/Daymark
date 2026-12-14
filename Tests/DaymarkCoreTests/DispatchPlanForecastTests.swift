import XCTest
@testable import DaymarkCore

final class DispatchPlanForecastTests: XCTestCase {
    private let day = TaskCapture.date("2029-06-13")!
    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Simulation.sqlite"))
    }

    func testForecastRemovesOnlyApprovedTimeAndPreservesVisitedPrefix() throws {
        let db = try database()
        let service = ErrandService(database: db)
        var first = WorkItem(title: "Print pickup")
        first.duration = 15
        try db.storeTask(first)
        let a = ErrandStop(place: "Printer", taskID: first.id)
        let b = ErrandStop(place: "Editor", after: a.id)
        let c = ErrandStop(place: "Depôt", optional: true, after: b.id)
        let draft = DispatchPlan(title: "Outing", day: day, origin: "Studio", leave: 540,
                                 due: 632, defaultTravel: 10, stops: [a, b, c])
        let plan = try service.save(draft)
        let route = try XCTUnwrap(plan.solve(tasks: [first]).best)
        let proposal = try service.review(plan, route: route, now: day)
        let booked = try service.reserve(proposal, now: day)
        let marked = try service.mark(booked, visit: a.id, done: true)
        try db.setCompleted(first.id, done: true, at: day)
        let tasks = try db.all(WorkItem.self)
        XCTAssertFalse(marked.hasNewConflict(tasks: tasks, calendarBlocks: []))
        let result = try marked.simulate(.init(at: b.id, minutes: 25), tasks: tasks)
        XCTAssertEqual(result.best?.visits.first, route.visits.first)
        XCTAssertEqual(result.best?.order, [a.id, b.id])
        XCTAssertEqual(result.best?.skipped, [c.id])
        XCTAssertEqual(result.best?.margin, 7)
        XCTAssertThrowsError(try marked.simulate(.init(at: a.id, minutes: 15), tasks: tasks))
        var new = WorkItem(title: "Appointment")
        new.day = day
        new.minute = 620
        new.duration = 40
        XCTAssertTrue(marked.hasNewConflict(tasks: tasks + [new], calendarBlocks: []))
        let busy = try marked.simulate(.init(at: b.id, minutes: 25), tasks: tasks + [new])
        XCTAssertNil(busy.best)
        XCTAssertTrue(busy.issues.contains { $0.kind == .busy })
        XCTAssertEqual(try db.all(WorkItem.self), tasks)
        XCTAssertEqual(try db.get(DispatchPlan.self, id: plan.id), marked)
        let missing = tasks.filter { $0.id != first.id }
        XCTAssertThrowsError(try marked.simulate(.init(at: b.id, minutes: 1), tasks: missing))
    }

    func testBackupPreservesApprovedBlocksAndReleaseVersions() throws {
        let db = try database()
        let service = ErrandService(database: db)
        let plan = DispatchPlan(title: "출고", day: day, origin: "문구점", leave: 540,
                                defaultTravel: 0, stops: [.init(place: "창고", service: 6)])
        let draft = try service.save(plan)
        let route = try XCTUnwrap(draft.solve().best)
        let approved = try service.reserve(service.review(draft, route: route, now: day), now: day)
        let file = db.url.deletingLastPathComponent().appendingPathComponent("Backup.sqlite")
        try db.backup(to: file)
        let restored = try Database(url: file)
        XCTAssertEqual(try restored.get(DispatchPlan.self, id: plan.id), approved)
        try ErrandService(database: restored).release(approved)
        XCTAssertEqual(try restored.all(WorkItem.self).count, 0)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        XCTAssertEqual(BackupCategory(kind: DispatchPlan.kind), .dispatch)
        XCTAssertNil(BackupCategory.dispatch.portable)
    }

    func testSixStopResultsMatchIndependentPermutationEnumeration() throws {
        // Each stop has its own opening hours and every directed leg differs.
        // This reference evaluates all complete permutations without pruning.
        let stops = (0..<6).map { i in
            ErrandStop(place: "S\(i)", service: 5 + 2 * i,
                       first: .init(530 + i * 10, 620 + 17 * i), second: .init(800, 860))
        }
        var draft = DispatchPlan(title: "Route", day: day, origin: "Studio", leave: 540, due: 800,
                                 waitLimit: 45, stops: stops)
        func drive(_ i: Int, _ j: Int) -> Int { (17 * i + 11 * j + 29) % 21 }
        for i in -1..<6 {
            for j in 0...6 where i != j && !(i < 0 && j == 6) {
                draft.setEstimate(from: i == -1 ? nil : stops[i].id, to: j == 6 ? nil : stops[j].id, minutes: drive(i, j))
            }
        }
        var valid = 0, best = Int.max
        func visit(_ route: [Int]) {
            if route.count < 6 {
                for j in 0..<6 where !route.contains(j) { visit(route + [j]) }
                return
            }
            var position = -1, minute = 540, waiting = 0
            for i in route {
                minute += drive(position, i)
                let stop = stops[i]
                let begin = max(stop.first.opens, minute)
                waiting += begin - minute
                minute = begin + stop.service
                // The second window cannot finish before the return deadline.
                if minute > stop.first.closes || waiting > 45 { return }
                position = i
            }
            let end = minute + drive(position, 6)
            if end > 800 { return }
            best = min(best, end)
            valid += 1
        }
        visit([])
        let report = try draft.solve()
        XCTAssertGreaterThan(valid, 0)
        XCTAssertEqual(report.feasibleCount, valid)
        XCTAssertEqual(report.best?.finish, best)
        XCTAssertEqual(report.missingLegs, 0)
    }
}
