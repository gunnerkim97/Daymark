import XCTest
@testable import DaymarkCore

final class TaskFitTests: XCTestCase {
    private let planner = Planner()
    private var day: Date { planner.addingDays(4, to: Date()) }
    private var options: TaskFit.Options { .init(request: .init(day: day)) }
    private func db() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("fit.sqlite"))
    }

    private func task(_ title: String = "One", minutes: Int = 20, at: Int? = nil) -> WorkItem {
        var row = WorkItem(title: title)
        row.createdAt = day
        if at != nil { row.day = day; row.minute = at }
        row.duration = minutes
        return row
    }

    func testRankingRespectsReadinessProjectsAndDeadline() throws {
        var old = Project(name: "Old")
        old.archived = true
        let current = Project(name: "Journal")
        var archived = task("Archive")
        archived.projectID = old.id
        var due = task("Due", minutes: 48)
        due.deadline = day
        due.projectID = current.id
        let unlock = task("First")
        var waiting = task("Waiting")
        waiting.waitsFor = [unlock.id]
        var planned = task("Planned", minutes: 10)
        planned.day = day
        var missed = task("Expired")
        missed.deadline = planner.addingDays(-1, to: day)
        var later = task("Future")
        later.day = planner.addingDays(1, to: day)
        let all = [archived, missed, later, planned, waiting, unlock, due]
        var selection = options
        func load() throws -> TaskFit.Report {
            try TaskFit.preview(tasks: all, projects: [old, current], options: selection)
        }
        let report = try load()
        XCTAssertEqual(report.suggestions.map(\.reason), [.due,.unlocks,.planned])
        XCTAssertEqual(report.suggestions.map(\.id), [due.id,unlock.id,planned.id])
        XCTAssertEqual(report.waiting, 1)
        XCTAssertEqual(report.missedDeadlines, 1)
        selection.shortestFirst = true
        XCTAssertEqual(try load().suggestions.first?.id, planned.id)
        selection.maximum = 30
        XCTAssertEqual(try load().suggestions.count, 2)
        selection.maximum = nil
        selection.projectID = current.id
        XCTAssertEqual(try load().suggestions.map(\.id), [due.id])
        selection.projectID = old.id
        XCTAssertThrowsError(try load())
        selection.projectID = nil
        selection.request.includeBacklog = false
        XCTAssertEqual(try load().suggestions.map(\.id), [planned.id])
    }

    func testFirstUsefulGapAndChoiceOfAnotherOpening() throws {
        let all = [task("Candidate", minutes: 25), task("Call", minutes: 45, at: 553), task("Trip", minutes: 60, at: 710)]
        var selection = options
        selection.request.gap = 5
        func load() throws -> TaskFit.Report { try TaskFit.preview(tasks: all, projects: [], options: selection) }
        let first = try load()
        XCTAssertEqual(first.openings.map(\.start), [540,603,775])
        XCTAssertEqual(first.selected?.start, 603)
        XCTAssertEqual(first.suggestions.first?.spareMinutes, 77)
        selection.endingAt = 548
        XCTAssertEqual(try load().suggestions.count, 0)
        selection.endingAt = 1020
        XCTAssertEqual(try load().suggestions.first?.change.after.minute, 775)
        selection.endingAt = 899
        XCTAssertNil(try load().selected)
    }

    func testFixedDownstreamCommitmentAndNoTimeTravel() throws {
        let first = task("Proof")
        var last = task("Print", at: 590)
        last.waitsFor = [first.id]
        let other = task("Call", minutes: 50, at: 540)
        let result = try TaskFit.preview(tasks: [first,last,other], projects: [], options: options)
        XCTAssertEqual(result.total, 0)
        var selection = options
        selection.request.now = planner.date(on: day, minute: 541)!.addingTimeInterval(0.1)
        let later = try TaskFit.preview(tasks: [first,last], projects: [], options: selection)
        XCTAssertEqual(later.selected?.start, 542)
        XCTAssertEqual(later.suggestions.first?.id, first.id)
    }

    func testOnlyChosenTaskChangesAndUndoChecksNewerEdits() throws {
        let db = try db()
        let one = task(), two = task("Other", minutes: 30)
        for row in [one,two] { try db.storeTask(row) }
        let report = try TaskFit.preview(tasks: [one,two], projects: [], options: options)
        let fit = try XCTUnwrap(report.suggestions.first { $0.id == one.id })
        try fit.reserve(options: options, in: db)
        XCTAssertEqual(try db.get(WorkItem.self, id: one.id)?.minute, 540)
        XCTAssertNil(try db.get(WorkItem.self, id: two.id)?.minute)
        XCTAssertThrowsError(try fit.reserve(options: options, in: db))
        try planner.apply([fit.change.reversed], to: db, allowConflicts: true)
        XCTAssertEqual(try db.get(WorkItem.self, id: one.id), one)
        try fit.reserve(options: options, in: db)
        var changed = fit.change.after
        changed.notes = "More important"
        try db.storeTask(changed)
        XCTAssertThrowsError(try planner.apply([fit.change.reversed], to: db, allowConflicts: true))
    }

    func testStaleTimeCalendarProjectAndDependencyPreventBooking() throws {
        let db = try db()
        var project = Project(name: "Studio")
        let a = task("Approve")
        var b = task("Publish")
        b.projectID = project.id
        b.waitsFor = [a.id]
        try db.save(project)
        try db.storeTask(a)
        try db.storeTask(b)
        try db.setCompleted(a.id, done: true)
        let result = try TaskFit.preview(tasks: db.all(WorkItem.self), projects: [project], options: options)
        let fit = try XCTUnwrap(result.suggestions.first)
        let busy = CalendarBusySpan(key: "fixture", start: planner.date(on: day, minute: 540)!,
                                    end: planner.date(on: day, minute: 615)!)
        let overlay = busy.blocks(in: DateInterval(start: day, duration: 86_400))
        XCTAssertThrowsError(try fit.reserve(options: options, in: db, calendarBlocks: overlay))
        XCTAssertThrowsError(try fit.reserve(options: options, in: db, now: busy.end))
        project.archived = true
        try db.save(project)
        XCTAssertThrowsError(try fit.reserve(options: options, in: db))
        project.archived = false
        try db.save(project)
        try db.setCompleted(a.id, done: false)
        XCTAssertThrowsError(try fit.reserve(options: options, in: db))
        XCTAssertNil(try db.get(WorkItem.self, id: b.id)?.minute)
    }
}
