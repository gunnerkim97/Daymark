import XCTest
@testable import DaymarkCore

final class ProjectFolderTests: XCTestCase {
    private func database() throws -> Database {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("개인 # \(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return try Database(url: url.appendingPathComponent("workspace.sqlite"))
    }

    private func directory(_ db: Database) -> URL { db.url.deletingLastPathComponent() }

    private func files(_ url: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [])
    }

    private func read(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    func testOnlySelectedContentAndLiteralMarkdownLeaveTheWorkspace() throws {
        let db = try database()
        var project = Project(name: "작업/../ \n[Image](https://example.org) | \\Project")
        project.details = "Check the date.\n![](https://example.org/image)"
        let secret = Project(name: "Outside project")
        var task = WorkItem(title: "Proof <img src='https://example.org'>")
        task.day = TaskCapture.date("2028-02-29")
        task.minute = 620
        task.priority = 3
        task.notes = "Private note\n~~~\n![image](https://example.org/remote)"
        task.projectID = project.id
        task.steps = [Step(title: "First"), Step(title: "Then print")]
        task.steps[0].isDone = true
        var hidden = WorkItem(title: "Unrelated task")
        hidden.projectID = secret.id
        task.waitsFor = [hidden.id]
        var done = WorkItem(title: "Done already")
        done.projectID = project.id
        done.completedAt = Date()
        project.milestones = [RoadmapMilestone(title: "Cover", day: try XCTUnwrap(task.day), taskID: task.id)]
        var attached = Note(title: "회의/준비", body: "one\n~~~\n<img src='https://example.org/private'>")
        attached.taskID = task.id
        attached.sourceURL = "https://example.org/file"
        var unrelated = Note(title: "Other files", body: "Unrelated note")
        unrelated.taskID = hidden.id
        attached.links = [unrelated.id]
        for item in [project, secret] { try db.save(item) }
        for item in [hidden, done, task] { try db.storeTask(item) }
        for item in [unrelated, attached] { try db.save(item) }
        try db.save(AgentProfile(name: "Hidden worker", provider: .omlx, model: "No model"))
        let snapshot = try ProjectFolder(in: db, includeLibrary: true)
        let plan = try snapshot.review(projects: [project.id])
        XCTAssertEqual(plan.taskCount, 1)
        XCTAssertEqual(plan.notes.map(\.id), [attached.id])
        XCTAssertThrowsError(try plan.write(to: directory(db), including: [unrelated.id]))
        let first = try plan.write(to: directory(db))
        let index = try read(first.appendingPathComponent("Index.md"))
        XCTAssertFalse(index.contains(secret.name))
        XCTAssertFalse(index.contains(attached.title))
        XCTAssertFalse(index.contains("Hidden worker"))
        XCTAssertFalse(index.contains("](" + "https"))
        XCTAssertTrue(index.contains("\\|"))
        XCTAssertEqual(try files(first).count, 2)
        let firstPage = try XCTUnwrap(files(first.appendingPathComponent("Projects")).first)
        XCTAssertFalse(firstPage.lastPathComponent.contains(".md."))
        XCTAssertFalse(firstPage.lastPathComponent.contains(".."))
        let content = try read(firstPage)
        XCTAssertEqual(try plan.markdown(for: XCTUnwrap(plan.groups.first)), content)
        XCTAssertThrowsError(try plan.markdown(for: XCTUnwrap(snapshot.groups.first { $0.id == secret.id })))
        XCTAssertFalse(content.contains(hidden.title))
        XCTAssertFalse(content.contains("Private note"))
        XCTAssertFalse(content.contains("Unrelated note"))
        XCTAssertFalse(content.contains(done.title))
        XCTAssertFalse(content.contains(attached.title))
        XCTAssertTrue(content.contains("2028-02-29  10:20"))
        XCTAssertTrue(content.contains("- [x] First"))
        XCTAssertTrue(content.contains("- [ ] Then print"))
        XCTAssertTrue(content.contains("## Milestones"))
        XCTAssertTrue(content.contains("Task outside this export"))
        XCTAssertTrue(content.contains("\n    ![](https"))
        XCTAssertTrue(content.contains("Proof \\<img"))
        let secondPlan = try snapshot.review(projects: [project.id], completed: true, taskNotes: true)
        let second = try secondPlan.write(to: directory(db), including: [attached.id])
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try read(firstPage), content)
        let noteFile = try XCTUnwrap(files(second.appendingPathComponent("Notes")).first)
        let exportedNote = try read(noteFile)
        XCTAssertEqual(secondPlan.markdown(for: try XCTUnwrap(secondPlan.notes.first)), exportedNote)
        XCTAssertTrue(exportedNote.contains("    <img src='https"))
        XCTAssertTrue(exportedNote.contains("    https://example.org/file"))
        XCTAssertFalse(exportedNote.contains(unrelated.id.uuidString))
        XCTAssertFalse(exportedNote.contains(hidden.title))
        let projectPath = try XCTUnwrap(exportedNote.components(separatedBy: "](../Projects/").last?.components(separatedBy: ")").first)
        XCTAssertEqual(projectPath, firstPage.lastPathComponent)
        let full = try read(XCTUnwrap(files(second.appendingPathComponent("Projects")).first))
        XCTAssertEqual(try secondPlan.markdown(for: XCTUnwrap(secondPlan.groups.first), including: [attached.id]), full)
        XCTAssertTrue(full.contains("Private note"))
        XCTAssertTrue(full.contains("\n    ![image](https"))
        XCTAssertTrue(full.contains("Done already"))
        XCTAssertTrue(full.contains("](../Notes/"))
        let path = try XCTUnwrap(full.components(separatedBy: "](../Notes/").last?.components(separatedBy: ")").first)
        XCTAssertEqual(path, noteFile.lastPathComponent)
        let permissions = try FileManager.default.attributesOfItem(atPath: noteFile.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        let mode = try FileManager.default.attributesOfItem(atPath: second.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o700)
    }

    func testMeetingNoteWithAnotherProjectNeedsExplicitApprovalAndStaysFrozen() throws {
        let db = try database()
        let left = Project(name: "One"), right = Project(name: "Two")
        var a = WorkItem(title: "Proof"), b = WorkItem(title: "Publish")
        a.projectID = left.id
        b.projectID = right.id
        var next = MeetingAction(title: "Publish")
        next.taskID = b.id
        let meeting = MeetingRecord(actions: [next])
        var note = Note(title: "Meeting", body: meeting.markdown)
        note.taskID = a.id
        note.meeting = meeting
        try db.save(left)
        try db.save(right)
        try db.storeTask(a)
        try db.storeTask(b)
        try db.save(note)
        let disabled = try ProjectFolder(in: db, includeLibrary: false).review(projects: [left.id])
        XCTAssertTrue(disabled.notes.isEmpty)
        let snapshot = try ProjectFolder(in: db, includeLibrary: true)
        let subset = try snapshot.review(projects: [left.id])
        XCTAssertEqual(subset.notes.first?.shared, true)
        let both = try snapshot.review(projects: [left.id, right.id])
        XCTAssertEqual(both.notes.first?.shared, false)
        XCTAssertEqual(both.notes.first?.taskCount, 2)
        note.body = "Changed after preview"
        try db.save(note)
        let URL = try both.write(to: directory(db), including: [note.id])
        let notes = try files(URL.appendingPathComponent("Notes"))
        XCTAssertEqual(notes.count, 1)
        XCTAssertFalse(try read(XCTUnwrap(notes.first)).contains("Changed after preview"))
        let projects = try files(URL.appendingPathComponent("Projects"))
        XCTAssertEqual(projects.count, 2)
        for page in projects { XCTAssertTrue(try read(page).contains("](../Notes/")) }
    }

    func testDecisionFilesUseTheFullHistoryWithoutExportingOtherRevisions() throws {
        let db = try database()
        let task = WorkItem(title: "Schedule the print run")
        try db.storeTask(task)
        let decisions = DecisionService(database: db)
        var draft = DecisionDraft()
        draft.topic = "Binding"
        draft.title = "Use a soft cover"
        draft.rationale = "Easier to distribute"
        draft.reviewOn = try XCTUnwrap(TaskCapture.date("2028-02-29"))
        draft.taskID = task.id
        let first = try decisions.apply(decisions.preview(draft)).note
        var later = DecisionDraft(replacing: first)
        later.title = "Retire this run"
        later.rationale = "A different edition will follow"
        later.retired = true
        let last = try decisions.apply(decisions.preview(later)).note
        let plan = try ProjectFolder(in: db, includeLibrary: true).review(projects: [nil])
        let prior = try XCTUnwrap(plan.notes.first { $0.id == first.id })
        let retired = try XCTUnwrap(plan.notes.first { $0.id == last.id })
        XCTAssertEqual(prior.decisionState, .replaced)
        XCTAssertEqual(retired.decisionState, .retired)
        XCTAssertTrue(plan.markdown(for: retired).contains("**Status**  Retired"))
        let folder = try plan.write(to: directory(db), including: [prior.id])
        let paths = try files(folder.appendingPathComponent("Notes"))
        XCTAssertEqual(paths.count, 1)
        let text = try read(XCTUnwrap(paths.first))
        XCTAssertEqual(text, plan.markdown(for: prior))
        XCTAssertTrue(text.contains("**Topic**  Binding"))
        XCTAssertTrue(text.contains("**Revision**  1"))
        XCTAssertTrue(text.contains("**Status**  Replaced"))
        XCTAssertTrue(text.contains("**Review on**  2028-02-29"))
        XCTAssertFalse(text.contains(last.title))
        XCTAssertFalse(text.contains(last.body))
    }

    func testArchivedMissingAndDuplicateNamesStaySeparate() throws {
        let db = try database()
        let project = Project(name: "Report")
        let duplicate = Project(name: "Report")
        var archived = Project(name: "Old")
        archived.archived = true
        let inbox = WorkItem(title: "No project")
        var stranded = WorkItem(title: "Missing project")
        stranded.projectID = UUID()
        for item in [project, duplicate, archived] { try db.save(item) }
        for item in [inbox, stranded] { try db.save(item) }
        let snapshot = try ProjectFolder(in: db, includeLibrary: false)
        XCTAssertEqual(snapshot.groups.count, 3)
        XCTAssertThrowsError(try snapshot.review(projects: [archived.id]))
        XCTAssertThrowsError(try snapshot.review(projects: []))
        let plan = try snapshot.review(projects: [project.id, duplicate.id, nil])
        XCTAssertEqual(plan.taskCount, 1)
        let records = try plan.write(to: directory(db))
        let pages = try files(records.appendingPathComponent("Projects"))
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(Set(pages.map(\.lastPathComponent)).count, 3)
        let content = try pages.map(read).joined()
        XCTAssertTrue(content.contains("No project"))
        XCTAssertFalse(content.contains("Missing project"))
        XCTAssertThrowsError(try plan.write(to: db.url))
        XCTAssertThrowsError(try plan.write(to: XCTUnwrap(Foundation.URL(string: "https://example.org"))))
    }
}
