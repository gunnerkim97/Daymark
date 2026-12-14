import XCTest
@testable import DaymarkCore

final class CaptureLanguageTests: XCTestCase {
    private func calendar(_ zone: String = "Asia/Seoul") throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func database() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("Capture.sqlite"))
    }

    func testEquivalentEnglishAndKoreanPlans() throws {
        let cal = try calendar()
        let monday = try XCTUnwrap(TaskCapture.date("2026-12-14", calendar: cal))
        let nearMidnight = monday.addingTimeInterval(86_399)
        let cases = [
            "Edit the cover tomorrow at 3:15 pm for 45 minutes due Friday #writing +\"Field journal\" !!",
            "Edit the cover tomorrow 3:15PM 45m by Friday #writing +“Field journal” !!",
            "Edit the cover 내일 오후 3시 15분 45분 금요일까지 #writing +\"Field journal\" !!",
            "내일 오후3시15분에 Edit the cover 45분 마감 금요일 #writing +\"Field journal\" !!",
            "내일 오후 3:15 Edit the cover 45m 이번 주 금요일 마감 #writing +\"Field journal\" !!"
        ]
        for line in cases {
            let capture = TaskCapture(line, now: nearMidnight, calendar: cal)
            let item = capture.task
            XCTAssertNil(capture.problem(calendar: cal), line)
            XCTAssertTrue(capture.parsed, line)
            XCTAssertEqual(item.title, "Edit the cover", line)
            XCTAssertEqual(item.day, TaskCapture.date("2026-12-15", calendar: cal), line)
            XCTAssertEqual(item.deadline, TaskCapture.date("2026-12-18", calendar: cal), line)
            XCTAssertEqual(item.minute, 915, line)
            XCTAssertEqual(item.duration, 45, line)
            XCTAssertEqual(item.tags, ["writing"], line)
            XCTAssertEqual(item.priority, 2, line)
            XCTAssertEqual(capture.projectName, "Field journal", line)
        }
    }

    func testRecurringDaysAndWeekBoundaries() throws {
        let cal = try calendar()
        let sunday = try XCTUnwrap(TaskCapture.date("2026-12-27", calendar: cal))
        let monday = TaskCapture.date("2026-12-28", calendar: cal)
        for input in ["every Monday", "매주 월요일", "매주 월요일에", "월요일마다"] {
            let item = TaskCapture("Review \(input)", now: sunday, calendar: cal).task
            XCTAssertEqual(item.repetition, .weekly)
            XCTAssertEqual(item.title, "Review")
            XCTAssertEqual(item.day, monday)
        }
        for input in ["every weekday", "on weekdays", "평일마다", "repeat:weekdays"] {
            let item = TaskCapture("Stretch \(input)", now: sunday, calendar: cal).task
            XCTAssertEqual(item.repetition, .weekdays)
            XCTAssertEqual(item.day, monday)
        }
        for (phrase, rule) in [("every month", Repetition.monthly), ("매달", .monthly), ("매일", .daily),
                               ("매년", .yearly), ("every day", .daily), ("every week", .weekly)] {
            let item = TaskCapture("Report \(phrase)", now: sunday, calendar: cal).task
            XCTAssertEqual(item.title, "Report", phrase)
            XCTAssertEqual(item.repetition, rule)
            XCTAssertEqual(item.day, sunday)
        }
        for phrase in ["next Friday", "다음주 금요일", "다음 주 금요일", "in 5 days", "5일 후", "5일후"] {
            let item = TaskCapture("Report \(phrase)", now: sunday, calendar: cal).task
            XCTAssertEqual(item.day, TaskCapture.date("2027-01-01", calendar: cal), phrase)
        }
        let item = TaskCapture("Review on Sunday by next Sunday", now: sunday, calendar: cal).task
        XCTAssertEqual(item.day, sunday)
        XCTAssertEqual(item.deadline, TaskCapture.date("2027-01-03", calendar: cal))
    }

    func testDeadlineAloneDoesNotScheduleAndRepeatFollowsCompletion() throws {
        let db = try database()
        let day = try XCTUnwrap(TaskCapture.date("2026-12-23"))
        for token in ["due:2026-12-25", "by Friday", "due in 2 days", "due by Friday", "금요일까지", "마감:모레", "모레 마감", "due the day after tomorrow"] {
            let task = TaskCapture("Publish \(token)", now: day).task
            XCTAssertNil(task.day, token)
            XCTAssertEqual(task.title, "Publish", token)
            XCTAssertEqual(task.deadline, TaskCapture.date("2026-12-25"), token)
        }
        let source = "Publish 매주 수요일 10:00 금요일까지\n  - 검토 내일 15분\n  - [x] 공지"
        let batch = BatchCapture(database: db)
        let plan = try batch.preview(source, now: day)
        XCTAssertEqual(plan.rows[0].deadline, TaskCapture.date("2026-12-25"))
        XCTAssertEqual(plan.rows[0].repetition, .weekly)
        XCTAssertEqual(plan.rows[0].steps[0].title, "검토 내일 15분")
        let created = try batch.apply(plan, now: day).tasks[0]
        XCTAssertEqual(created.repetition, .weekly)
        let first = try db.setCompleted(created.id, done: true, at: day)
        let nextID = try XCTUnwrap(first.nextID)
        let next = try XCTUnwrap(db.get(WorkItem.self, id: nextID))
        XCTAssertEqual(next.day, TaskCapture.date("2026-12-30"))
        XCTAssertEqual(next.deadline, TaskCapture.date("2027-01-01"))
        XCTAssertEqual(next.minute, 600)
        XCTAssertFalse(next.steps[1].isDone)
    }

    func testClockAndEstimatePhrases() throws {
        for (phrase, minute) in [("오전 12시", 0), ("오후12시 반", 750), ("오전 9시 05분에", 545),
                                  ("오후 3시반", 930), ("9pm", 1260), ("at noon", 720), ("at midnight", 0),
                                  ("at 8", 480), ("at 8 am", 480), ("12am", 0), ("12:30 pm", 750)] {
            let task = TaskCapture("Call \(phrase)").task
            XCTAssertEqual(task.title, "Call", phrase)
            XCTAssertEqual(task.minute, minute, phrase)
            XCTAssertNotNil(task.day, phrase)
        }
        for phrase in ["1h30m", "1h 30m", "1시간30분", "1시간 30분", "for 90 minutes", "90분", "for 1 hour 30 minutes", "1시간 반", "90min"] {
            let task = TaskCapture("Draft \(phrase)").task
            XCTAssertEqual(task.title, "Draft", phrase)
            XCTAssertEqual(task.duration, 90, phrase)
            XCTAssertNil(task.minute, phrase)
        }
        let display = TaskCapture("지도에 경로 표시 45분").task
        XCTAssertEqual(display.title, "지도에 경로 표시")
        XCTAssertEqual(display.duration, 45)
        for phrase in ["26:93", "9:5", "13pm", "오후 14시", "24:00", "1:2", "00am", "99시", "at 300", "24h10m"] {
            let task = TaskCapture("Test \(phrase)").task
            XCTAssertEqual(task.title, "Test \(phrase)", phrase)
            XCTAssertNil(task.minute, phrase)
        }
    }

    func testAmbiguousFieldRequiresReviewAndLiteralOverridePreservesSource() throws {
        let db = try database()
        for phrase in ["today tomorrow", "금요일까지 마감 내일", "at 8 09:00", "15m 20m", "+Studio +Home",
                       "매일 매년", "! !!", "by Friday at 3pm", "by 3pm", "금요일 오후 3시까지", "2027-02-30 10:15"] {
            let input = "Review \(phrase) #tag"
            let capture = TaskCapture(input)
            XCTAssertNotNil(capture.problem(), input)
            XCTAssertEqual(capture.task.title, input)
            XCTAssertNil(capture.task.day)
            XCTAssertEqual(capture.task.tags, [])
            XCTAssertThrowsError(try capture.save(in: db))
        }
        let service = BatchCapture(database: db)
        let plan = try service.preview("Review today tomorrow")
        XCTAssertFalse(plan.rows[0].selected)
        XCTAssertThrowsError(try service.apply(plan, lines: [1]))
        let literal = try plan.editing(line: 1, title: plan.rows[0].source, shortcuts: false, projectID: nil)
        XCTAssertEqual(try service.apply(literal).tasks[0].title, "Review today tomorrow")
    }

    func testProtectedPhrasesAndNoTitlePreserveLiteralContent() {
        for input in ["Today", "내일 오후 3시", "today #todo", "Read Friday Night Lights", "Weekly review",
                      "Review every other Monday", "Save https://example.org/today", "Some   text", "Discuss 적분"] {
            let capture = TaskCapture(input)
            XCTAssertFalse(capture.parsed, input)
            XCTAssertEqual(capture.task.title, input)
        }
        let text = ##"Read   "Friday  at 9am" \tomorrow \#literal \studio\file #new 20m"##
        let capture = TaskCapture(text)
        XCTAssertEqual(capture.task.title, #"Read   "Friday  at 9am" tomorrow #literal \studio\file"#)
        XCTAssertEqual(capture.task.tags, ["new"])
        XCTAssertEqual(capture.task.duration, 20)
        XCTAssertNil(capture.task.day)
        XCTAssertNil(capture.task.minute)
        XCTAssertEqual(TaskCapture("메모 “내일 오후 3시” 금요일까지").task.title, "메모 “내일 오후 3시”")
    }

    func testUnexpectedDatesAndLongInputPreserveSource() throws {
        let day = try XCTUnwrap(TaskCapture.date("2028-02-27"))
        let phrase = TaskCapture("Send the day after tomorrow", now: day)
        XCTAssertEqual(phrase.task.title, "Send")
        XCTAssertEqual(phrase.task.day, TaskCapture.date("2028-02-29"))
        let after = TaskCapture("Read after tomorrow", now: day)
        XCTAssertEqual(after.task.title, "Read after tomorrow")
        XCTAssertNil(after.task.day)
        for source in ["Send by noon", "Send 2027-02-29", "제출 오후 2시까지", String(repeating: "x", count: 8_193)] {
            let result = TaskCapture(source, now: day)
            XCTAssertEqual(result.task.title, source)
            XCTAssertNotNil(result.problem())
        }
    }

    func testDSTAndWeekdayRolloverUseCivilTime() throws {
        let la = try calendar("America/Los_Angeles")
        let spring = try XCTUnwrap(TaskCapture.date("2027-03-13", calendar: la))
        let invalid = TaskCapture("Call tomorrow at 2:30am", now: spring, calendar: la)
        XCTAssertNotNil(invalid.problem(calendar: la))
        let fall = try XCTUnwrap(TaskCapture.date("2027-11-06", calendar: la))
        let repeated = TaskCapture("Call tomorrow 1:30am", now: fall, calendar: la)
        XCTAssertNil(repeated.problem(calendar: la))
        let brazil = try calendar("America/Sao_Paulo")
        let date = try XCTUnwrap(TaskCapture.date("2018-11-04", calendar: brazil))
        let item = TaskCapture("Task tomorrow", now: date, calendar: brazil).task
        XCTAssertEqual(item.day, TaskCapture.date("2018-11-05", calendar: brazil))
    }

    func testProjectValidationAndGuardedUndo() throws {
        let db = try database()
        var capture = TaskCapture("Print +\"Field journal\"")
        capture.assignProject(from: [], fallback: UUID())
        let existing = Project(name: "Field   JOURNAL")
        try db.save(existing)
        XCTAssertThrowsError(try capture.save(in: db))
        capture.assignProject(from: [existing], fallback: nil)
        let saved = try capture.save(in: db)
        XCTAssertEqual(saved.tasks[0].projectID, existing.id)
        XCTAssertNil(saved.newProject)
        XCTAssertThrowsError(try capture.save(in: db))
        try Triage(database: db).undo(saved)
        try db.save(Project(name: "Field journal"))
        capture.assignProject(from: try db.all(Project.self), fallback: nil)
        XCTAssertNotNil(capture.issue)
        XCTAssertThrowsError(try capture.save(in: db))
        let newCapture = TaskCapture("검토 +촬영")
        let result = try newCapture.save(in: db)
        let newID = try XCTUnwrap(result.newProject?.id)
        XCTAssertEqual(result.tasks[0].projectID, newID)
        try Triage(database: db).undo(result)
        XCTAssertNil(try db.get(Project.self, id: newID))
        let receipt = try newCapture.save(in: db)
        var task = receipt.tasks[0]
        task.title = "Edited"
        try db.storeTask(task)
        XCTAssertThrowsError(try Triage(database: db).undo(receipt))
        XCTAssertEqual(try db.all(WorkItem.self).first?.title, "Edited")
    }
}
