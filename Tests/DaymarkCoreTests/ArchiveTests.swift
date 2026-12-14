import XCTest
import SQLite3
@testable import DaymarkCore

final class ArchiveTests: XCTestCase {
    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("휴대용 # \(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Daymark.sqlite"))
    }

    private func fill(_ db: Database) throws {
        let project = Project(name: "원고, 작업")
        var task = WorkItem(title: "원고 \"첫 장\" 검토")
        task.day = try XCTUnwrap(TaskCapture.date("2027-01-02", calendar: Calendar(identifier: .gregorian)))
        task.deadline = try XCTUnwrap(TaskCapture.date("2027-01-04", calendar: Calendar(identifier: .gregorian)))
        task.minute = 550
        task.duration = 35
        task.projectID = project.id
        task.priority = 2
        task.reminder = 55
        task.steps = [Step(title: "Check the “intro”"), Step(title: "검토, 반영")]
        task.steps[1].isDone = true
        task.tags = ["읽기", "a,b", "🌱"]
        task.notes = "One, \"two\"\r\nthree\nfour"
        task.repetition = .weekly
        var note = Note(title: "Research notes", body: "긴 문장 🌅 하나")
        note.taskID = task.id
        note.sourceURL = "https://example.org/guide"
        var question = ResearchQuestion(title: "Where do we start?", taskID: task.id)
        question.sourceIDs = [note.id]; question.reviewedIDs = [note.id]
        question.highlights = [try ResearchHighlight(source: note, range: NSRange(note.body.startIndex..., in: note.body), comment: "테스트")]
        var synthesis = Note(title: "Answer", body: "Choose a title.")
        synthesis.links = [note.id]
        question.synthesisID = synthesis.id
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var focus = FocusSession(task: task, minutes: 25, now: start)
        focus.finish(at: start.addingTimeInterval(500))
        var reflection = DailyRecord(day: try XCTUnwrap(task.day))
        reflection.win = "외부 검토 완료"
        try db.save(project)
        try db.storeTask(task)
        try db.save(note)
        try db.save(synthesis)
        try db.save(question)
        try db.save(focus)
        try db.save(reflection)
        try db.save(FocusSession(minutes: 5))
        try db.save(AgentProfile(name: "Excluded model", provider: .llamaCpp, model: "private"))
        try db.save(Routine(title: "Excluded schedule", action: .dayPlan, schedule: .interval(minutes: 90)))
    }

    func testJSONRoundTripLinksCivilDatesAndBackup() throws {
        let source = try store(), target = try store()
        try fill(source)
        let bytes = try ArchiveIO.export(.json, from: source)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(text.contains("2027-01-02"))
        XCTAssertTrue(text.contains("2027-01-04"))
        XCTAssertFalse(text.contains("Excluded"))
        let preview = try ArchiveIO.preview(bytes, format: .json, in: target)
        XCTAssertEqual(preview.additions, 7)
        XCTAssertEqual(preview.unresolvedLinks(in: Set(ArchiveSection.allCases)), 0)
        XCTAssertTrue(try target.all(WorkItem.self).isEmpty)
        let backup = try preview.merge()
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertTrue(try ArchiveBackup.decode(Data(contentsOf: backup)).tasks.isEmpty)
        XCTAssertEqual(try target.all(Project.self), try source.all(Project.self))
        XCTAssertEqual(try target.all(WorkItem.self), try source.all(WorkItem.self))
        XCTAssertEqual(try target.all(Note.self), try source.all(Note.self))
        XCTAssertEqual(try target.all(ResearchQuestion.self), try source.all(ResearchQuestion.self))
        XCTAssertEqual(try target.all(DailyRecord.self), try source.all(DailyRecord.self))
        XCTAssertEqual(try target.all(FocusSession.self), try source.all(FocusSession.self).filter { !$0.active })
        XCTAssertTrue(try target.all(AgentProfile.self).isEmpty)
        XCTAssertTrue(try target.all(Routine.self).isEmpty)
        let repeatPlan = try ArchiveIO.preview(bytes, format: .json, in: target)
        XCTAssertEqual(repeatPlan.additions, 0)
        XCTAssertEqual(repeatPlan.counts.reduce(0) { $0 + $1.unchanged }, 7)
        XCTAssertThrowsError(try repeatPlan.merge())
    }

    func testBackupRecoveryReadsPrivateCopyAndPreservesLocalConflict() throws {
        let source = try store(), target = try store()
        try fill(source)
        var task = try XCTUnwrap(source.all(WorkItem.self).first)
        task.title = "Local edit"
        try target.save(task)
        let backup = source.url.deletingLastPathComponent().appendingPathComponent("휴대용 copy.sqlite")
        try source.backup(to: backup)
        let original = try Data(contentsOf: backup)
        let preview = try ArchiveIO.preview(file: backup, format: .sqlite, in: target)
        XCTAssertEqual(preview.skippedTimers, 1)
        XCTAssertEqual(preview.conflicts.count, 1)
        XCTAssertEqual(preview.additions, 6)
        try preview.merge()
        XCTAssertEqual(try target.all(WorkItem.self).first?.title, "Local edit")
        XCTAssertTrue(try target.all(AgentProfile.self).isEmpty)
        XCTAssertTrue(try target.all(Routine.self).isEmpty)
        XCTAssertEqual(try Data(contentsOf: backup), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path + "-wal"))
        XCTAssertThrowsError(try ArchiveIO.preview(file: target.url, format: .sqlite, in: target))
        XCTAssertThrowsError(try ArchiveIO.preview(Data("wrong".utf8), format: .sqlite, in: target))
    }

    func testTravelKeepsCivilDaysAndActualFocusInstants() throws {
        let zone = NSTimeZone.default
        defer { NSTimeZone.default = zone }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let original = try store()
        try fill(original)
        let json = try ArchiveIO.export(.json, from: original)
        let csv = try ArchiveIO.export(.csv, from: original)
        let before = try XCTUnwrap(original.all(WorkItem.self).first)
        let focus = try XCTUnwrap(original.all(FocusSession.self).first { !$0.active })
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let calendar = Calendar(identifier: .gregorian)
        let localDay = try XCTUnwrap(TaskCapture.date("2027-01-02", calendar: calendar))
        let deadline = try XCTUnwrap(TaskCapture.date("2027-01-04", calendar: calendar))
        for (bytes, kind) in [(json, ArchiveFormat.json), (csv, ArchiveFormat.csv)] {
            let target = try store()
            try ArchiveIO.preview(bytes, format: kind, in: target).merge()
            let task = try XCTUnwrap(target.all(WorkItem.self).first)
            XCTAssertEqual(task.day, localDay)
            XCTAssertEqual(task.deadline, deadline)
            XCTAssertEqual(task.minute, 550)
            XCTAssertEqual(task.createdAt, before.createdAt)
            if kind == .json {
                XCTAssertEqual(try target.all(DailyRecord.self).first?.day, localDay)
                XCTAssertEqual(try target.all(FocusSession.self).first, focus)
            }
        }
    }

    func testContentAllowlistAndDigestConsistency() throws {
        let db = try store()
        let article = NoteDigest.Article(title: "Calendar updates", detail: "One release", address: "https://example.org")
        let digest = NoteDigest.reading(articles: [article], repositories: false, firstRun: true)
        var report = Note(title: "Morning report", body: digest.markdown)
        report.digest = digest
        var content = ArchiveContent()
        content.notes = [report]
        let bytes = try Database.encoder().encode(content)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let profile = AgentProfile(name: "Excluded model", provider: .llamaCpp, model: "example")
        let schedule = Routine(title: "Excluded schedule", action: .dayPlan, schedule: .interval(minutes: 90))
        object["profiles"] = try JSONSerialization.jsonObject(with: Database.encoder().encode([profile]))
        object["routines"] = try JSONSerialization.jsonObject(with: Database.encoder().encode([schedule]))
        object["settings"] = ["alerts": true]
        let modified = try JSONSerialization.data(withJSONObject: object)
        let plan = try ArchiveIO.preview(modified, format: .json, in: db)
        XCTAssertEqual(plan.additions, 1)
        try plan.merge()
        XCTAssertEqual(try db.all(Note.self).first?.displayDigest, digest)
        XCTAssertTrue(try db.all(AgentProfile.self).isEmpty)
        XCTAssertTrue(try db.all(Routine.self).isEmpty)
        report.body = "Different text"
        report.digest = digest
        content.notes = [report]
        XCTAssertThrowsError(try ArchiveIO.preview(Database.encoder().encode(content), format: .json, in: db))
    }

    func testRecurringTaskLinksAndReflectionDayConflicts() throws {
        let source = try store(), target = try store()
        try fill(source)
        let task = try XCTUnwrap(source.all(WorkItem.self).first)
        try source.setCompleted(task.id, done: true)
        var reflection = DailyRecord(day: try XCTUnwrap(task.day))
        reflection.win = "Keep this local reflection"
        try target.save(reflection)
        let plan = try ArchiveIO.preview(ArchiveIO.export(.json, from: source), format: .json, in: target)
        XCTAssertEqual(plan.conflicts.first?.section, .reflections)
        XCTAssertEqual(plan.unresolvedLinks(in: [.tasks]), 2)
        XCTAssertEqual(plan.unresolvedLinks(in: [.projects, .tasks]), 0)
        try plan.merge()
        XCTAssertEqual(try target.all(DailyRecord.self), [reflection])
        let tasks = try target.all(WorkItem.self)
        XCTAssertEqual(tasks.count, 2)
        XCTAssertEqual(tasks.first(where: \.isDone)?.nextID, tasks.first(where: { !$0.isDone })?.id)
    }

    func testFailedBackupAndMidImportFailureDoNotChangeContent() throws {
        let bytes = Data("title,project\nStart,New".utf8)
        let blocked = try store()
        let folder = blocked.url.deletingLastPathComponent().appendingPathComponent("Backups")
        try Data("Existing file".utf8).write(to: folder)
        let first = try ArchiveIO.preview(bytes, format: .csv, in: blocked)
        XCTAssertThrowsError(try first.merge())
        XCTAssertTrue(try blocked.all(Project.self).isEmpty)
        XCTAssertEqual(try Data(contentsOf: folder), Data("Existing file".utf8))

        let db = try store()
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(db.url.path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }
        // Simulate a failure after inserting a project but before saving its task.
        let trigger = """
        CREATE TRIGGER reject_task BEFORE INSERT ON records
        WHEN NEW.kind = 'task' BEGIN SELECT RAISE(ABORT, 'Test failure'); END;
        """
        XCTAssertEqual(sqlite3_exec(handle, trigger, nil, nil, nil), SQLITE_OK)
        let plan = try ArchiveIO.preview(bytes, format: .csv, in: db)
        XCTAssertEqual(plan.additions, 2)
        XCTAssertThrowsError(try plan.merge())
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        let copy = db.url.deletingLastPathComponent().appendingPathComponent("custom.sqlite")
        try db.backup(to: copy)
        XCTAssertThrowsError(try ArchiveIO.preview(file: copy, format: .sqlite, in: blocked))
    }

    func testSelectionAndStalePreviewAcrossConnections() throws {
        let db = try store(), source = try store()
        try fill(source)
        let bytes = try ArchiveIO.export(.json, from: source)
        let plan = try ArchiveIO.preview(bytes, format: .json, in: db)
        XCTAssertGreaterThan(plan.unresolvedLinks(in: [.notes]), 0)
        try Database(url: db.url).save(Project(name: "New activity"))
        XCTAssertThrowsError(try plan.merge())
        XCTAssertTrue(try db.all(Note.self).isEmpty)
        let second = try ArchiveIO.preview(bytes, format: .json, in: db)
        try second.merge(sections: [.notes])
        XCTAssertEqual(try db.all(Note.self).count, 2)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        let rest = try ArchiveIO.preview(bytes, format: .json, in: db)
        XCTAssertEqual(rest.additions, 5)
        try rest.merge()
        XCTAssertEqual(try db.all(WorkItem.self).first?.id, try db.all(Note.self).compactMap(\.taskID).first)
    }

    func testCSVPreservesNestedStepsUnicodeQuotesAndFormulaText() throws {
        let db = try store(), target = try store()
        try fill(db)
        let markers = ["=1+2", "  @note", "＝SUM(3)", "+5", "-10", "\tspace", "'keep", "'=keep", "line\n\"hello\",🌱"]
        for marker in markers {
            var item = WorkItem(title: marker)
            item.notes = marker
            try db.save(item)
        }
        let bytes = try ArchiveIO.export(.csv, from: db)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(text.contains("\"'=1+2\""))
        XCTAssertTrue(text.contains("\"'  @note\""))
        XCTAssertTrue(text.contains("\"'＝SUM(3)\""))
        let preview = try ArchiveIO.preview(bytes, format: .csv, in: target)
        try preview.merge()
        XCTAssertEqual(try target.all(WorkItem.self), try db.all(WorkItem.self))
        XCTAssertEqual(try target.all(Project.self).first?.id, try db.all(Project.self).first?.id)
        XCTAssertEqual(try ArchiveIO.preview(bytes, format: .csv, in: target).additions, 0)
    }

    func testCSVHeaderAliasesAndStableImportIdentity() throws {
        let db = try store()
        let bytes = Data("""
        제목,프로젝트,날짜,시간,duration,마감일,priority,description,labels,checklist,status,other
        "검토, 확인",편집,2027-01-02,09:30,1h,2027-01-04,high,"둘
        째","a,b","[x] First | [ ] Next",완료,test
        "검토, 확인",편집,,,30m,,low,,,,"open",
        """.utf8)
        let plan = try ArchiveIO.preview(bytes, format: .csv, in: db)
        XCTAssertEqual(plan.ignoredColumns, ["other"])
        XCTAssertEqual(plan.additions, 3)
        try plan.merge()
        let tasks = try db.all(WorkItem.self)
        XCTAssertEqual(tasks.count, 2)
        let first = try XCTUnwrap(tasks.first)
        XCTAssertEqual(first.title, "검토, 확인")
        XCTAssertEqual(first.notes, "둘\n째")
        XCTAssertEqual(first.minute, 570)
        XCTAssertEqual(first.duration, 60)
        XCTAssertEqual(first.steps.map(\.isDone), [true,false])
        XCTAssertEqual(first.priority, 3)
        XCTAssertTrue(first.isDone)
        let again = try ArchiveIO.preview(bytes, format: .csv, in: db)
        XCTAssertEqual(again.additions, 0)
        XCTAssertEqual(again.conflicts.count, 0)
    }

    func testMalformedInputsNeverWritePartialResults() throws {
        let db = try store()
        for text in ["name,time\nBad,10:30", "task,day\nBad,2026-02-29", "title\n\"bad", "title,id\nA,z",
                     "task,day,time\nA,2027-05-01,03:+5", "task,day\nA,2027-1--02", "task,day\nA,0000-01-02",
                     "task,created_at\nA,2026-02-29T12:00:00Z", "task,completed_at\nA,2027-01-01T12:34:56Zextra",
                     "title,duration\nA,999999999999999999h", "title\nA,B", "task,name\nA,B", "name,priority\nA,7",
                     "name,steps\nA,[broken", "title,notes\nGood,ok\nBad,not\"quoted"] {
            XCTAssertThrowsError(try ArchiveIO.preview(Data(text.utf8), format: .csv, in: db))
        }
        var snapshot = ArchiveContent()
        var task = WorkItem(title: "A")
        let step = Step(title: "Duplicate")
        task.steps = [step, step]
        snapshot.tasks = [task]
        XCTAssertThrowsError(try ArchiveIO.preview(Database.encoder().encode(snapshot), format: .json, in: db))
        task.steps = []; task.minute = Int.max
        snapshot.tasks = [task]
        XCTAssertThrowsError(try ArchiveIO.preview(Database.encoder().encode(snapshot), format: .json, in: db))
        task.minute = nil
        snapshot.tasks = [task, task]
        XCTAssertThrowsError(try ArchiveIO.preview(Database.encoder().encode(snapshot), format: .json, in: db))
        snapshot.tasks = [task]; snapshot.version = 99
        XCTAssertThrowsError(try ArchiveIO.preview(Database.encoder().encode(snapshot), format: .json, in: db))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }
}
