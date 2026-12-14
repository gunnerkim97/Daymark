import XCTest
import DaymarkCore

final class PlannerTests: XCTestCase {
    private var planner: Planner {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        // Stored civil days follow the current system zone during persistence.
        return Planner(calendar: calendar)
    }
    private var monday: Date {
        planner.calendar.date(from: DateComponents(year: 2026, month: 12, day: 14))!
    }

    private func task(_ title: String, _ start: Int? = nil, for duration: Int = 30, day: Date? = nil,
                      priority: Int = 0, due: Date? = nil) -> WorkItem {
        var item = WorkItem(title: title)
        item.minute = start
        item.day = day ?? (start == nil ? nil : monday)
        item.duration = duration
        item.priority = priority
        item.deadline = due
        return item
    }

    private func temporaryDatabase() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("tasks.sqlite"))
    }

    func testOverlapsNeverInflateTotals() {
        let items = [task("A", 540, for: 90), task("B", 570, for: 90), task("C", 600, for: 30),
                     task("D", 660), task("E", 675)]
        let day = planner.day(monday, tasks: items)
        XCTAssertEqual(day.bookedMinutes, 165)
        XCTAssertEqual(day.conflictMinutes, 75)
        XCTAssertEqual(day.blocks.map(\.hasConflict), [true, true, true, true, true])
        XCTAssertEqual(day.clusters().map(\.lanes), [3, 2])
        XCTAssertEqual(day.freeSlots(in: 480..<800, gap: 10), [480..<530, 715..<800])
        XCTAssertEqual(day.freeSlots(in: 600..<630), [])
    }

    func testSweepMatchesMinuteByMinuteOracleWithDenseRandomData() {
        var value: UInt64 = 246_810
        func next(_ range: Int) -> Int {
            value = value &* 6_364_136_223_846_793_005 &+ 1
            return Int((value >> 32) % UInt64(range))
        }
        for n in [0, 1, 5, 10, 40, 100, 500] {
            let items = (0..<n).map { task("T\($0)", next(1440), for: next(180) + 1) }
            var occupied = Array(repeating: 0, count: 1440)
            for item in items {
                let start = item.minute!
                for minute in start..<min(1440, start + item.duration) { occupied[minute] += 1 }
            }
            let day = planner.day(monday, tasks: items)
            XCTAssertEqual(day.bookedMinutes, occupied.filter { $0 > 0 }.count)
            XCTAssertEqual(day.conflictMinutes, occupied.filter { $0 > 1 }.count)
            for block in day.blocks {
                XCTAssertEqual(block.hasConflict, occupied[block.start..<block.end].contains { $0 > 1 })
            }
        }
    }

    func testShortTasksCanShareScreenSpaceWithoutFalseConflict() {
        let day = planner.day(monday, tasks: [task("A", 0, for: 2), task("B", 2, for: 5), task("C", 22)])
        XCTAssertEqual(day.conflictMinutes, 0)
        XCTAssertTrue(day.blocks.allSatisfy { !$0.hasConflict })
        XCTAssertEqual(day.clusters(minimumMinutes: 20).map(\.lanes), [2, 1])
    }

    func testOvernightAndDeadlineBoundaries() {
        let tomorrow = planner.addingDays(1, to: monday)
        let late = task("Late", 1410, for: 70, due: monday)
        let first = task("Early", 30, day: tomorrow)
        let days = planner.days(starting: monday, count: 2, tasks: [late, first])
        XCTAssertEqual(days[0].bookedMinutes, 30)
        XCTAssertTrue(days[0].blocks[0].continuesTomorrow)
        XCTAssertTrue(days[0].blocks[0].isLate)
        XCTAssertTrue(days[1].blocks[0].continuesFromYesterday)
        XCTAssertEqual(days[1].bookedMinutes, 60)
        XCTAssertEqual(days[1].conflictMinutes, 10)
        XCTAssertFalse(planner.isLate(task("Just in time", 1410, due: monday)))
        XCTAssertEqual(planner.warnings(for: late, tasks: [late, first]).count, 2)
        XCTAssertEqual(planner.warnings(for: first, tasks: [late]), ["Overlaps “Late”."])
    }

    func testMonthStartsOnConfiguredWeekday() {
        let dates = planner.monthGrid(containing: monday)
        XCTAssertEqual(dates.count, 35)
        XCTAssertEqual(dates.first, planner.addingDays(-14, to: monday))
        XCTAssertEqual(planner.calendar.component(.weekday, from: dates.last!), 1)
        let february = planner.calendar.date(from: DateComponents(year: 2021, month: 2, day: 3))!
        XCTAssertEqual(planner.monthGrid(containing: february).count, 28)
    }

    func testMissingLocalStartAndCivilTimeAcrossDST() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let planner = Planner(calendar: calendar)
        let spring = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        XCTAssertNil(planner.date(on: spring, minute: 150))
        XCTAssertTrue(calendar.isDate(planner.date(on: spring, minute: 180)!, inSameDayAs: spring))
        XCTAssertEqual(planner.addingDays(1, to: spring).timeIntervalSince(spring), 23 * 3600)
        let preview = planner.preview(tasks: [task("Write")], request: .init(day: spring, now: spring,
                                                                           start: 120, end: 300))
        XCTAssertEqual(preview.changes.first?.after.minute, 180)
    }

    func testPreviewHonorsFixedBlocksDeadlineAndPriority() {
        var done = task("Already finished", for: 15, day: monday, priority: 3)
        done.completedAt = monday
        let tomorrow = planner.addingDays(1, to: monday)
        let source = [task("Meeting", 605, for: 55), task("Urgent", for: 30, due: monday),
                      task("Backlog", for: 45, priority: 3), task("Dated", for: 15, day: monday),
                      task("Overdue", due: planner.addingDays(-1, to: monday)),
                      task("Too big", for: 181), task("Later", day: tomorrow), done]
        let request = PlannerRequest(day: monday, now: monday, start: 540, end: 720, gap: 5)
        let preview = planner.preview(tasks: source, request: request)
        XCTAssertEqual(preview.changes.map { $0.after.title }, ["Urgent", "Dated", "Backlog"])
        XCTAssertEqual(preview.changes.compactMap { $0.after.minute }, [540, 585, 675], "Each slot must leave the gap")
        XCTAssertEqual(Set(preview.deferred.map { $0.item.title }), ["Overdue", "Too big"])
    }

    func testPreviewDefersPinnedTasksAndExclusionsFreeSpace() {
        let tomorrow = planner.addingDays(1, to: monday)
        let items = [task("A", for: 60, day: monday, priority: 3), task("B", for: 30, day: monday),
                     task("C", for: 60), task("Due", for: 65, due: monday)]
        var request = PlannerRequest(day: monday, now: monday, days: 2, start: 540, end: 600)
        var preview = planner.preview(tasks: items, request: request)
        XCTAssertEqual(preview.changes.map { $0.after.title }, ["A", "C"])
        XCTAssertEqual(preview.changes.last?.after.day, tomorrow)
        XCTAssertEqual(Set(preview.deferred.map { $0.item.title }), ["B", "Due"])
        request.excluded.insert(items[0].id)
        request.includeBacklog = false
        preview = planner.preview(tasks: items, request: request)
        XCTAssertEqual(preview.changes.map { $0.after.title }, ["B"])
        XCTAssertTrue(preview.deferred.isEmpty)
    }

    func testPlanningSkipsPastMinutesAndWeekends() {
        let friday = planner.addingDays(4, to: monday)
        let now = planner.date(on: friday, minute: 540)!.addingTimeInterval(1)
        let items = [task("Late morning", for: 45, day: friday), task("Big block", for: 60),
                     task("Weekend", day: planner.addingDays(1, to: friday))]
        let request = PlannerRequest(day: friday, now: now, days: 4, start: 540, end: 600, skipWeekends: true)
        let preview = planner.preview(tasks: items, request: request)
        XCTAssertEqual(preview.changes.first?.after.minute, 555)
        XCTAssertEqual(preview.changes.last?.after.day, planner.addingDays(7, to: monday))
        XCTAssertEqual(preview.deferred.first?.item.title, "Weekend")
    }

    func testAtomicApplyAndUndoWithRecentAgentEdit() throws {
        let db = try temporaryDatabase()
        let other = try Database(url: db.url)
        let a = task("Draft", for: 40), b = task("Review")
        try db.save(a)
        try db.save(b)
        let changes = [PlannerChange(a, day: monday, minute: 600), PlannerChange(b, day: monday, minute: 660)]
        try planner.apply(changes, to: db)
        XCTAssertEqual(try other.get(WorkItem.self, id: b.id)?.minute, 660)
        try planner.apply(changes.map(\.reversed), to: db)
        XCTAssertNil(try other.get(WorkItem.self, id: a.id)?.day)
        var edited = b
        edited.notes = "Added by another connection"
        try other.save(edited)
        XCTAssertThrowsError(try planner.apply(changes, to: db))
        XCTAssertNil(try db.get(WorkItem.self, id: a.id)?.day)
        XCTAssertEqual(try db.get(WorkItem.self, id: b.id)?.notes, edited.notes)
    }

    func testApplyRechecksConflictsAndRejectsBadTimes() throws {
        let db = try temporaryDatabase()
        let item = task("A")
        try db.save(item)
        let proposed = planner.preview(tasks: [item], request: .init(day: monday, now: monday))
        try db.save(task("New conflict", 545))
        XCTAssertThrowsError(try planner.apply(proposed.changes, to: db))
        XCTAssertThrowsError(try planner.apply([PlannerChange(item, day: monday, minute: -1)], to: db))
        XCTAssertNil(try db.get(WorkItem.self, id: item.id)?.day)
        try planner.apply(proposed.changes, to: db, allowConflicts: true)
        XCTAssertEqual(try db.get(WorkItem.self, id: item.id)?.minute, 540)
    }
}
