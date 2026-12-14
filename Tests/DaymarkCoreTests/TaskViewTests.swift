import XCTest
@testable import DaymarkCore

final class TaskViewTests: XCTestCase {
    private func database() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("Views.sqlite"))
    }
    private func calendar(_ zone: String) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: zone)!
        result.firstWeekday = 2
        return result
    }
    private func make(_ title: String, plan: Date? = nil, due: Date? = nil, done: Bool = false) -> WorkItem {
        var task = WorkItem(title: title)
        task.day = plan
        task.deadline = due
        if done { task.completedAt = Date() }
        return task
    }

    func testRelativeDatesInNewYorkAndSeoulAcrossClockChanges() throws {
        for zone in ["America/New_York", "Asia/Seoul"] {
            let cal = calendar(zone)
            for month in [3, 11] {
                let day = month == 3 ? 7 : 1
                let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2027, month: month, day: day, hour: 21)))
                let today = cal.startOfDay(for: now)
                let tasks = (-8...16).map {
                    let date = cal.date(byAdding: .day, value: $0, to: today)
                    return make(String($0), plan: date, due: date)
                } + [make("Unset")]
                func values(_ filter: TaskViewDate, at now: Date, deadline: Bool = false) -> [String] {
                    var rule = TaskViewRule()
                    if deadline { rule.due = filter } else { rule.planned = filter }
                    let matches = rule.filter(tasks, projects: [], now: now, calendar: cal)
                    XCTAssertEqual(matches.count, rule.count(tasks, projects: [], now: now, calendar: cal))
                    return matches.map(\.title)
                }
                XCTAssertEqual(values(.any, at: now).count, 26)
                XCTAssertEqual(values(.set, at: now).count, 25)
                XCTAssertEqual(values(.unset, at: now), ["Unset"])
                XCTAssertEqual(values(.today, at: now), ["0"])
                XCTAssertEqual(values(.past, at: now), (-8...(-1)).map(String.init))
                XCTAssertEqual(values(.future, at: now), (1...16).map(String.init))
                XCTAssertEqual(values(.tomorrow, at: now, deadline: true), ["1"])
                XCTAssertEqual(values(.nextSeven, at: now, deadline: true), (0...6).map(String.init))
                let beginning = cal.dateInterval(of: .weekOfYear, for: today)!.start
                let first = cal.dateComponents([.day], from: today, to: beginning).day!
                XCTAssertEqual(values(.thisWeek, at: now), (first...(first + 6)).map(String.init))
                XCTAssertEqual(values(.nextWeek, at: now), ((first + 7)...(first + 13)).map(String.init))
                let two = cal.date(byAdding: .day, value: 2, to: today)!
                XCTAssertEqual(values(.nextSeven, at: two), (2...8).map(String.init))
                XCTAssertEqual(values(.today, at: two), ["2"])
            }
        }
    }

    func testMidnightOffsetTransitionDoesNotIncludeTomorrowInToday() throws {
        let cal = calendar("America/Sao_Paulo")
        func local(_ day: Int) throws -> Date {
            let noon = try XCTUnwrap(cal.date(from: DateComponents(year: 2018, month: 11, day: day, hour: 12)))
            return cal.startOfDay(for: noon)
        }
        let first = try local(4)
        let tasks = try (4...11).map { try make(String($0), plan: local($0)) }
        var view = TaskViewRule()
        view.planned = .today
        XCTAssertEqual(view.filter(tasks, projects: [], now: first, calendar: cal).map(\.title), ["4"])
        view.planned = .tomorrow
        XCTAssertEqual(view.filter(tasks, projects: [], now: first, calendar: cal).map(\.title), ["5"])
        view.planned = .nextSeven
        XCTAssertEqual(view.count(tasks, projects: [], now: first, calendar: cal), 7)
        view.planned = .any
        view.todayList = true
        XCTAssertEqual(view.filter(tasks, projects: [], now: first, calendar: cal).map(\.title), ["4"])
    }

    func testTodayAndOverdueAgreeWithTaskListAndDistinguishPlanFromDeadline() throws {
        let cal = calendar("Asia/Seoul")
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let tasks = [
            make("Inbox"), make("Due", due: today), make("Scheduled", plan: today),
            make("Finished", plan: today, done: true), make("Done due", due: today, done: true),
            make("Late", plan: yesterday, due: today), make("Late deadline", plan: tomorrow, due: yesterday),
            make("Tomorrow", plan: tomorrow)
        ]
        var rule = TaskViewRule()
        func values() -> [String] { rule.filter(tasks, projects: [], now: today, calendar: cal).map(\.title) }
        rule.todayList = true
        rule.state = .all
        XCTAssertEqual(values(), ["Due", "Scheduled", "Finished", "Late"])
        rule.state = .open
        XCTAssertEqual(values(), ["Due", "Scheduled", "Late"])
        rule.overdue = true
        XCTAssertEqual(values(), ["Late"])
        rule.todayList = false
        XCTAssertEqual(values(), tasks.filter { $0.isOverdue(asOf: today, calendar: cal) }.map(\.title))
        rule.state = .done
        XCTAssertNotNil(rule.issue(projects: []))
        XCTAssertTrue(values().isEmpty)
        rule.state = .open
        rule.overdue = false
        rule.planned = .unset
        rule.due = .today
        XCTAssertEqual(values(), ["Due"])
    }

    func testMixedTagMatchingProjectFiltersPhraseAndBounds() throws {
        let project = Project(name: "Studio")
        var task = make("Review")
        task.tags = ["Print", "사진"]
        task.steps = [Step(title: "강변 사진 색감 확인")]
        task.notes = "Send to Mina"
        task.priority = 2
        task.duration = 45
        task.projectID = project.id
        let tasks = [task, make("Another")]
        var rule = TaskViewRule()
        func values() -> [String] { rule.filter(tasks, projects: [project]).map(\.title) }
        rule.tags = ["#PRINT", "미완료"]
        XCTAssertEqual(values(), ["Review"])
        rule.tagMode = .all
        XCTAssertTrue(values().isEmpty)
        rule.tags = ["print", "#사진", "PRINT"]
        XCTAssertEqual(values(), ["Review"])
        rule.tagMode = .exclude
        XCTAssertEqual(values(), ["Another"])
        rule.tags = []
        rule.unassigned = true
        XCTAssertEqual(values(), ["Another"])
        rule.unassigned = false
        rule.projectID = project.id
        rule.text = "색감 확인"
        rule.minPriority = 2
        rule.maxMinutes = 45
        XCTAssertEqual(values(), ["Review"])
        rule.text = "mina"
        XCTAssertEqual(values(), ["Review"])
        rule.maxMinutes = 44
        XCTAssertTrue(values().isEmpty)
        rule.maxMinutes = nil
        rule.minPriority = 3
        XCTAssertTrue(values().isEmpty)
    }

    func testRenamedArchivedAndRemovedProjectsPreserveExactScope() throws {
        let db = try database()
        let store = TaskViewStore(database: db)
        var group = Project(name: "Atelier")
        let other = Project(name: "Atelier")
        try db.save(group)
        try db.save(other)
        var task = make("Sketch")
        task.projectID = group.id
        try db.save(task)
        var rule = TaskViewRule(name: "My studio")
        rule.projectID = group.id
        let saved = try store.save(rule)
        group.name = "Workshop"
        group.archived = true
        try db.save(group)
        XCTAssertEqual(saved.count([task], projects: [other, group]), 1)
        XCTAssertNil(saved.issue(projects: [group]))
        try db.delete(Project.self, id: group.id)
        XCTAssertNotNil(saved.issue(projects: [other]))
        XCTAssertEqual(saved.count([task], projects: [other]), 0)
        XCTAssertThrowsError(try store.save(saved, replacing: saved))
        try store.delete(saved)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testOptimisticSaveConflictCopyAndDeletionSafeguardsAcrossConnections() throws {
        let db = try database()
        let store = TaskViewStore(database: db)
        let other = TaskViewStore(database: try Database(url: db.url))
        var draft = TaskViewRule(name: "  Press proofs  ")
        draft.tags = ["#work", "사진", "WORK"]
        draft.text = "  river "
        let original = try store.save(draft)
        XCTAssertEqual(original.name, "Press proofs")
        XCTAssertEqual(original.text, "river")
        XCTAssertEqual(original.tags, ["work", "사진"])
        var edit = original
        edit.pinned = false
        let next = try other.save(edit, replacing: original)
        XCTAssertThrowsError(try store.save(original, replacing: original))
        XCTAssertThrowsError(try store.delete(original))
        XCTAssertThrowsError(try store.save(next.copy(named: "PRESS PROOFS")))
        let copy = try store.save(original.copy(named: "River"))
        XCTAssertNotEqual(copy.id, next.id)
        XCTAssertThrowsError(try store.save(copy, replacing: next))
        try other.delete(next)
        XCTAssertThrowsError(try store.save(next, replacing: next))
        XCTAssertEqual(try db.all(TaskViewRule.self), [copy])
    }

    func testStartersAreStableReadOnlyAndValuesAreValidated() throws {
        let db = try database()
        let store = TaskViewStore(database: db)
        XCTAssertEqual(Set(TaskViewRule.starters.map(\.id)).count, 4)
        for starter in TaskViewRule.starters {
            XCTAssertTrue(starter.isStarter)
            XCTAssertFalse(starter.pinned)
            XCTAssertThrowsError(try store.save(starter))
            XCTAssertThrowsError(try store.delete(starter))
            XCTAssertThrowsError(try store.save(starter.copy(named: starter.name)))
            XCTAssertFalse(try store.save(starter.copy(named: starter.name + " copy")).isStarter)
        }
        var invalid = TaskViewRule(name: "    ")
        XCTAssertThrowsError(try store.save(invalid))
        invalid.name = "Two\nlines"
        XCTAssertThrowsError(try store.save(invalid))
        invalid.name = "Test"
        invalid.maxMinutes = 0
        XCTAssertThrowsError(try store.save(invalid))
        invalid.maxMinutes = 1441
        XCTAssertThrowsError(try store.save(invalid))
        invalid.maxMinutes = 1
        invalid.minPriority = 4
        XCTAssertThrowsError(try store.save(invalid))
        invalid.minPriority = 3
        invalid.unassigned = true
        invalid.projectID = UUID()
        XCTAssertThrowsError(try store.save(invalid))
        invalid.projectID = nil
        invalid.tags = ["#"]
        XCTAssertThrowsError(try store.save(invalid))
    }
}
