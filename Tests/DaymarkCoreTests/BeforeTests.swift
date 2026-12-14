import XCTest
@testable import DaymarkCore

final class BeforeTests: XCTestCase {
    private let today = Date(timeIntervalSince1970: 1_762_240_000)
    private let message = "Check the spine on a folded sample."

    private func workspace() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("Checks.sqlite"))
    }

    private func task(_ database: Database, title: String = "Check jacket", project: UUID? = nil,
                      tags: [String] = ["print"], repeatDaily: Bool = false) throws -> WorkItem {
        var item = WorkItem(title: title)
        item.tags = tags
        item.projectID = project
        item.day = today
        if repeatDaily { item.repetition = .daily }
        try database.storeTask(item)
        return try XCTUnwrap(database.get(WorkItem.self, id: item.id))
    }

    @discardableResult
    private func local(_ database: Database, _ work: WorkItem, _ scope: BeforeCondition = .tag("print"),
                       at moment: BeforeMoment = .focus) throws -> BeforeRule {
        let service = BeforeService(database: database)
        let preview = try service.preview(task: work, condition: scope, moment: moment, instruction: .personal(message))
        return try service.save(preview).saved
    }

    private func row(_ database: Database, _ item: WorkItem, _ scene: BeforeMoment = .focus,
                     now: Date? = nil) throws -> BeforeMatch {
        let board = try BeforeService(database: database).board(for: item.id, moment: scene, now: now ?? today)
        return try XCTUnwrap(board.job(item.id)?.matches.first)
    }

    func testExactTagsProjectIdentityAndMoment() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let gallery = Project(name: "Gallery"), other = Project(name: "Gallery")
        try db.save(gallery)
        try db.save(other)
        let jacket = try task(db, project: gallery.id)
        let paper = try task(db, title: "Print proof", project: gallery.id, tags: ["#PrInT", "ＰＲＩＮＴ"])
        let prefix = try task(db, title: "#print", project: gallery.id, tags: ["printer", "preprint"])
        let sameName = try task(db, title: "Wrong project", project: other.id)
        _ = try task(db, title: "No project")
        XCTAssertTrue(try service.board().topics.isEmpty)
        let preview = try service.preview(task: jacket, condition: .tag("print"), moment: .focus,
                                          instruction: .personal("  " + message))
        XCTAssertEqual(Set(preview.topic.matches.map(\.task.id)), [jacket.id, paper.id])
        XCTAssertEqual(preview.topic.text, message)
        XCTAssertEqual(preview.topic.test(jacket), .pending)
        XCTAssertEqual(preview.topic.test(paper), .pending)
        XCTAssertEqual(preview.topic.test(prefix), .otherTag)
        XCTAssertEqual(preview.topic.test(sameName), .otherProject)
        let receipt = try service.save(preview)
        XCTAssertThrowsError(try service.save(preview))
        XCTAssertThrowsError(try local(db, jacket))
        XCTAssertEqual(try service.board(moment: .focus, now: today).today.count, 2)
        XCTAssertTrue(try service.board(moment: .agent).jobs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: MemoryCatalog.directory(db).path))
        let companion = BeforeService(database: try Database(url: db.url))
        let match = try row(db, paper)
        _ = try companion.choose(.checked, for: match)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertEqual(try service.board(now: today).today.map(\.id), [jacket.id])
        XCTAssertEqual(try row(db, paper).decision, .checked)
        XCTAssertEqual(try service.board().topics.first?.test(paper), .responded(.checked))
        XCTAssertThrowsError(try service.choose(.dismissed, for: match))
        _ = try service.choose(nil, for: row(db, paper))
        XCTAssertEqual(try service.board().pending.count, 2)
    }

    func testPrivateTagAndProjectVariantsNeverExposePreviewTextOrTotals() throws {
        let db = try workspace()
        let service = BeforeService(database: db)
        let recipient = Project(name: "api_key=TEST_VALUE")
        try db.save(recipient)
        let protected = try task(db, project: recipient.id)
        let one = try local(db, protected)
        let two = try local(db, task(db, tags: ["print", "#비공개"]))
        _ = try task(db, tags: ["#print", "＃ＰＲＩＶＡＴＥ"])
        _ = try task(db, tags: ["print", "password=TEST_VALUE"])
        try service.share(true, rule: one)
        try service.share(true, rule: two)
        let board = try service.board()
        XCTAssertEqual(board.pending.count, 4)
        XCTAssertTrue(board.pending.allSatisfy(\.sensitive))
        XCTAssertEqual(try service.sharedCounts().openTasks, 0)
        XCTAssertEqual(try service.sharedCounts().checksDue, 0)
    }

    func testSameNameRenameArchiveReassignmentAndTaskVersions() throws {
        let db = try workspace(), service = BeforeService(database: db)
        var gallery = Project(name: "Gallery")
        let other = Project(name: "Gallery")
        try db.save(gallery)
        try db.save(other)
        var item = try task(db, project: gallery.id)
        let original = item
        try local(db, item)
        let first = try row(db, item)
        gallery.name = "Visitor center"
        try db.save(gallery)
        XCTAssertThrowsError(try service.choose(.checked, for: first))
        XCTAssertEqual(try row(db, item).projectName, gallery.name)
        _ = try service.choose(.checked, for: row(db, item))
        let checked = try row(db, item)
        item.projectID = other.id
        try db.storeTask(item)
        XCTAssertTrue(try service.board().jobs.isEmpty)
        try db.storeTask(original)
        XCTAssertNil(try row(db, original).decision)
        XCTAssertThrowsError(try service.choose(nil, for: checked))
        gallery.archived = true
        try db.save(gallery)
        XCTAssertTrue(try service.board().pending.isEmpty)
        try db.delete(Project.self, id: gallery.id)
        XCTAssertNil(try service.board().topics.first?.text)
    }

    func testUnassignedIndividualAndKoreanNormalization() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let first = try task(db, tags: ["인쇄"])
        let second = try task(db, tags: ["인쇄".decomposedStringWithCanonicalMapping])
        _ = try task(db, tags: ["인쇄물"])
        try local(db, first, .tag("인쇄"))
        try local(db, first, .task(first.id))
        XCTAssertEqual(try service.board().pending.count, 2)
        XCTAssertEqual(try service.board().job(first.id)?.pending.count, 2)
        XCTAssertEqual(try service.board().job(second.id)?.pending.count, 1)
        XCTAssertThrowsError(try local(db, first, .project))
        XCTAssertThrowsError(try local(db, first, .task(second.id)))
        XCTAssertThrowsError(try local(db, first, .tag("인")))
        for unsafe in ["", "line\nbreak", "line\tbreak", "bad\u{202e}text", String(repeating: "a", count: 241),
                       "api_key=not-a-credential"] {
            XCTAssertThrowsError(try service.preview(task: first, condition: .task(first.id), moment: .focus,
                                                    instruction: .personal(unsafe)))
        }
    }

    func testSkipConsumesOnlyRelevantAttemptOrNextCivilDay() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let item = try task(db)
        let other = try task(db)
        try local(db, item)
        try local(db, item, at: .agent)
        let request = AgentRequest(prompt: "Review the proof", taskID: item.id)
        _ = try service.choose(.skipped, for: row(db, item), now: today)
        _ = try service.choose(.skipped, for: row(db, item, .agent), now: today)
        try db.save(FocusSession(task: other, minutes: 10, now: today))
        var privateRun = AgentRun(title: "Mask", agent: "Offline", provider: .external, request: request)
        privateRun.maskedDraft = true
        try db.save(privateRun)
        privateRun.id = UUID()
        privateRun.maskedDraft = nil
        privateRun.diaryAssist = true
        try db.save(privateRun)
        privateRun.id = UUID()
        privateRun.diaryAssist = nil
        privateRun.memoryExtraction = true
        try db.save(privateRun)
        privateRun.id = UUID()
        privateRun.memoryExtraction = nil
        privateRun.memoryAnswer = true
        try db.save(privateRun)
        privateRun.id = UUID()
        privateRun.memoryAnswer = nil
        privateRun.teamBatchID = UUID()
        try db.save(privateRun)
        XCTAssertEqual(try row(db, item).decision, .skipped)
        XCTAssertEqual(try row(db, item, .agent).decision, .skipped)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        XCTAssertNil(try row(db, item, now: tomorrow).decision)
        try db.save(FocusSession(task: item, minutes: 25, now: today))
        XCTAssertNil(try row(db, item).decision)
        XCTAssertEqual(try row(db, item, .agent).decision, .skipped)
        let run = AgentRun(title: "Fresh", agent: "Offline", provider: .external, request: request)
        try db.save(run)
        XCTAssertNil(try row(db, item, .agent).decision)
        XCTAssertEqual(try db.get(AgentRun.self, id: run.id)?.request, request)
        XCTAssertFalse(String(decoding: try Database.encoder().encode(request), as: UTF8.self).contains(message))
    }

    func testRestoreAndUndoCannotDuplicateAReplacementRule() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let work = try task(db)
        let first = try local(db, work)
        let retire = try service.setRetired(true, rule: first)
        let second = try local(db, work)
        XCTAssertThrowsError(try service.setRetired(false, rule: retire.saved))
        XCTAssertThrowsError(try service.undo(retire))
        XCTAssertEqual(try service.board().pending.first?.pending.map(\.rule.id), [second.id])
        try service.remove(second)
        try service.setRetired(false, rule: retire.saved)
        XCTAssertEqual(try service.board().pending.first?.pending.map(\.rule.id), [first.id])
    }

    func testRecurringTaskAndSeparateRetirement() throws {
        let db = try workspace(), service = BeforeService(database: db)
        var original = try task(db, repeatDaily: true)
        try local(db, original)
        _ = try service.choose(.dismissed, for: row(db, original))
        original.duration = 45
        try db.storeTask(original)
        XCTAssertEqual(try row(db, original).decision, .dismissed)
        let completed = try db.setCompleted(original.id, done: true, at: today)
        let following = try XCTUnwrap(completed.nextID)
        let pending = try XCTUnwrap(service.board().pending.first)
        XCTAssertEqual(pending.id, following)
        let rule = try XCTUnwrap(pending.pending.first?.rule)
        let retirement = try service.setRetired(true, rule: rule)
        XCTAssertTrue(try service.board().jobs.isEmpty)
        try service.undo(retirement)
        XCTAssertEqual(try service.board().pending.first?.id, following)
        XCTAssertThrowsError(try service.remove(rule))
        try service.remove(XCTUnwrap(service.board().topics.first?.rule))
        XCTAssertTrue(try service.board().topics.isEmpty)
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testTodayPlannedOrDueAndLocalPrivacy() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let plain = try task(db)
        var due = try task(db, title: "Due")
        due.day = nil
        due.deadline = today
        try db.save(due)
        _ = try task(db, title: "A private job", tags: ["print", "private"])
        _ = try task(db, title: "A hidden job", tags: ["print", "비공개"])
        _ = try task(db, title: "Another hidden job", tags: ["print", "#no-memory"])
        let rule = try local(db, plain)
        XCTAssertThrowsError(try service.sharedCounts())
        XCTAssertEqual(try service.board(now: today).today.filter(\.sensitive).count, 3)
        try service.share(true, rule: rule)
        let totals = try service.sharedCounts(now: today)
        XCTAssertEqual(totals, .init(rules: 1, openTasks: 2, checksDue: 2, tasksToday: 2))
        XCTAssertFalse(String(decoding: try Database.encoder().encode(totals), as: UTF8.self).contains(plain.title))
        _ = try service.choose(.checked, for: row(db, plain))
        XCTAssertEqual(try service.sharedCounts(now: today).tasksToday, 1)
        let old = try XCTUnwrap(service.board().topics.first?.rule)
        let edit = try service.preview(task: plain, condition: .tag("print"), moment: .focus,
                                       instruction: .personal("New wording"), replacing: old)
        let change = try service.save(edit)
        XCTAssertEqual(try service.board().pending.count, 5)
        XCTAssertThrowsError(try service.sharedCounts())
        try service.undo(change)
        XCTAssertThrowsError(try service.sharedCounts())
        XCTAssertEqual(try row(db, plain).decision, .checked)
    }

    func testScopePreviewAndGuardedUndo() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let other = try Database(url: db.url)
        let project = Project(name: "Gallery")
        try db.save(project)
        let first = try task(db, project: project.id, tags: [])
        let old = try service.preview(task: first, condition: .project, moment: .focus, instruction: .personal(message))
        _ = try task(other, project: project.id, tags: [])
        XCTAssertThrowsError(try service.save(old))
        try local(db, first, .project)
        XCTAssertEqual(try service.board().pending.count, 2)
        let receipt = try service.choose(.checked, for: row(db, first))
        try service.undo(receipt)
        XCTAssertNil(try row(db, first).decision)
        let again = try service.choose(.checked, for: row(db, first))
        try other.storeTask(first)
        XCTAssertThrowsError(try service.undo(again))
        XCTAssertNil(try row(db, first).decision)
    }

    func testWeekPlannerSkipsZeroesOnlyInSummary() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let calendar = Calendar.current
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12)))
        var a = try task(db)
        a.day = date
        a.deadline = date
        try db.storeTask(a)
        var b = try task(db)
        b.day = date
        b.deadline = calendar.date(byAdding: .day, value: 2, to: date)
        try db.storeTask(b)
        let first = try XCTUnwrap(db.get(WorkItem.self, id: a.id))
        try local(db, first)
        let board = try service.board(now: date)
        let week = board.week(from: date)
        XCTAssertEqual(week.map(\.jobs.count), [2, 0, 1, 0, 0, 0, 0])
        XCTAssertEqual(week.first?.jobs.map(\.id), board.today.map(\.id))
        XCTAssertEqual(week[2].jobs.map(\.id), [b.id])
        XCTAssertEqual(week.map { calendar.component(.hour, from: $0.date) }, [0, 0, 0, 0, 0, 0, 0])
    }

    func testBackupRestorationAndTaskLinkGuard() throws {
        let db = try workspace(), item = try task(db)
        let triage = Triage(database: db)
        try triage.ensureUnlinked([item.id])
        try local(db, item, .task(item.id))
        XCTAssertThrowsError(try triage.ensureUnlinked([item.id]))
        let receipt = try BeforeService(database: db).choose(.checked, for: row(db, item))
        let url = db.url.deletingLastPathComponent().appendingPathComponent("Copy.sqlite")
        try db.backup(to: url)
        XCTAssertEqual(try BackupInventory.scan(url, copy: true).entries[.before]?.count, 1)
        XCTAssertNil(BackupCategory.before.portable)
        let restored = try Database(url: url)
        XCTAssertEqual(try row(restored, item).decision, .checked)
        try BeforeService(database: db).undo(receipt)
        XCTAssertNil(try row(db, item).decision)
        XCTAssertEqual(try row(restored, item).decision, .checked)
    }

    func testDisabledChecksTasksFocusAgentsAndProjects() throws {
        let db = try workspace(), service = BeforeService(database: db)
        let project = Project(name: "Gallery")
        try db.save(project)
        let work = try task(db, project: project.id)
        let rule = try local(db, work)
        try local(db, work, at: .agent)
        try service.share(true, rule: rule)
        let displayed = try row(db, work)
        let other = try Database(url: db.url)
        let id = UUID()
        for disabled in ["tasks", "before"] {
            try other.save(BeforeSwitches(id: id, disabled: [disabled]))
            XCTAssertThrowsError(try service.board())
            XCTAssertThrowsError(try service.choose(.checked, for: displayed))
            XCTAssertThrowsError(try service.sharedCounts())
        }
        try other.save(BeforeSwitches(id: id, disabled: ["focus"]))
        XCTAssertEqual(try service.board().pending.first?.pending.map(\.rule.moment), [.agent])
        XCTAssertThrowsError(try service.sharedCounts())
        try other.save(BeforeSwitches(id: id, disabled: ["agents"]))
        XCTAssertEqual(try service.board().pending.first?.pending.map(\.rule.moment), [.focus])
        try other.save(BeforeSwitches(id: id, disabled: ["projects"]))
        XCTAssertTrue(try service.board().pending.isEmpty)
        try other.save(BeforeSwitches(id: id, disabled: []))
        XCTAssertEqual(try service.board().pending.first?.pending.count, 2)
    }
}
