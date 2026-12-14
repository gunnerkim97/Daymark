import XCTest
@testable import DaymarkCore

final class MeetingTests: XCTestCase {
    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Meeting.sqlite"))
    }

    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(TaskCapture.date(text, calendar: Calendar(identifier: .gregorian)))
    }

    private func sample() throws -> MeetingDraft {
        var draft = MeetingDraft(day: try date("2027-03-14"))
        draft.title = "인쇄 검토"
        draft.tags = ["print"]
        draft.meeting.agenda = "Select paper."
        draft.meeting.discussion = "Look into a local printer."
        draft.meeting.decisions = "Print the first proof on matte stock."
        draft.meeting.actions = [
            MeetingAction(title: "Proof the cover", owner: "민아", deadline: try date("2027-03-16")),
            MeetingAction(title: "Book the studio", owner: "Kim")
        ]
        return draft
    }

    func testDraftAndSelectivePublicationWithTaskBacklinks() throws {
        let db = try store()
        let service = MeetingService(database: db)
        let related = Note(title: "Binding guide")
        let context = WorkItem(title: "Review paper")
        let project = Project(name: "Print")
        try db.save(related)
        try db.storeTask(context)
        try db.save(project)
        var draft = try sample()
        draft.links = [related.id]
        draft.taskID = context.id
        let note = try service.save(draft)
        XCTAssertEqual(note.displayMeeting, draft.meeting)
        XCTAssertEqual(note.links, [related.id])
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        let plan = try service.preview(MeetingDraft(note: note), projectID: project.id)
        XCTAssertEqual(plan.rows.map(\.suggested), [true, true])
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        let saved = try service.apply(plan, creating: [plan.rows[0].id])
        let task = try XCTUnwrap(saved.tasks.first)
        XCTAssertEqual(task.title, "Proof the cover")
        XCTAssertEqual(task.projectID, project.id)
        XCTAssertEqual(task.tags, ["print"])
        XCTAssertNil(task.day)
        XCTAssertEqual(task.deadline, try date("2027-03-16"))
        XCTAssertTrue(task.notes.contains("민아"))
        XCTAssertTrue(task.notes.contains(DaymarkLink.record(.note, note.id).address))
        XCTAssertEqual(saved.note.relatedTaskIDs, [context.id, task.id])
        XCTAssertTrue(saved.note.body.contains(DaymarkLink.record(.task, task.id).address))
        let index = try LibraryIndex(notes: db.all(Note.self))
        XCTAssertEqual(index.context(query: "", taskID: task.id).first?.id, note.id)
        XCTAssertEqual(index.context(query: "", taskID: context.id).first?.id, note.id)
        XCTAssertEqual(index.context(query: "", taskID: task.id, noteID: note.id).first?.taskID, task.id)
        XCTAssertThrowsError(try service.apply(plan, creating: [plan.rows[0].id]))
        let again = try service.preview(MeetingDraft(note: saved.note))
        XCTAssertEqual(again.rows.map(\.id), [plan.rows[1].id])
        XCTAssertThrowsError(try service.apply(again, creating: [plan.rows[0].id]))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        let loaded = try Database(url: db.url)
        XCTAssertEqual(try loaded.get(Note.self, id: note.id), saved.note)
    }

    func testDuplicateSuggestionsLinkWithoutChangingAnExistingTask() throws {
        let db = try store()
        let service = MeetingService(database: db)
        var draft = try sample()
        draft.meeting.actions.append(MeetingAction(title: "  BOOK    the Studio"))
        var task = WorkItem(title: "proof the COVER")
        task.deadline = try date("2027-04-02")
        try db.storeTask(task)
        let original = try db.get(WorkItem.self, id: task.id)
        let plan = try service.preview(draft)
        XCTAssertEqual(plan.rows.map(\.suggested), [false, true, false])
        XCTAssertEqual(plan.rows[0].uniqueMatch?.id, task.id)
        let row = plan.rows[0].id
        XCTAssertThrowsError(try service.apply(plan, creating: [row], attaching: [row]))
        let saved = try service.apply(plan, creating: [plan.rows[1].id], attaching: [row])
        XCTAssertEqual(saved.note.relatedTaskIDs, [task.id, saved.tasks[0].id])
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), original)
        let undone = try service.undo(saved)
        XCTAssertEqual(undone.relatedTaskIDs, [])
        XCTAssertEqual(undone.displayMeeting?.actions, draft.meeting.actions)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id), original)
    }

    func testFreshConflictChecksAndFullRollback() throws {
        let db = try store()
        let other = try Database(url: db.url)
        let service = MeetingService(database: db)
        let draft = try sample()
        var project = Project(name: "Print")
        try db.save(project)
        let first = try service.preview(draft, projectID: project.id)
        project.name = "Renamed"
        try other.save(project)
        XCTAssertThrowsError(try service.apply(first, creating: [first.rows[0].id]))
        let second = try service.preview(draft)
        try other.storeTask(WorkItem(title: "Book the studio"))
        XCTAssertThrowsError(try service.apply(second, creating: Set(second.rows.map(\.id))))
        XCTAssertTrue(try db.all(Note.self).isEmpty)
        let note = try service.save(draft)
        let plan = try service.preview(MeetingDraft(note: note))
        var edited = note
        edited.title = "Updated"
        try other.save(edited)
        XCTAssertThrowsError(try service.apply(plan, creating: Set(plan.rows.map(\.id))))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        XCTAssertEqual(try db.get(Note.self, id: note.id)?.title, "Updated")
        var orphan = try sample()
        orphan.links = [UUID()]
        let stale = try service.preview(orphan)
        XCTAssertThrowsError(try service.apply(stale, creating: [stale.rows[0].id]))
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testPreserveUnsavedTextAsANewCopyWithoutCloningTasks() throws {
        let db = try store()
        let service = MeetingService(database: db)
        let plan = try service.preview(sample())
        let saved = try service.apply(plan, creating: [plan.rows[0].id])
        var local = MeetingDraft(note: saved.note)
        local.meeting.discussion = "Keep my edits"
        var other = MeetingDraft(note: saved.note)
        other.meeting.discussion = "The other editor"
        let newer = try service.save(other)
        XCTAssertThrowsError(try service.save(local))
        let copy = try service.saveCopy(local)
        XCTAssertNotEqual(copy.id, newer.id)
        XCTAssertEqual(try db.get(Note.self, id: newer.id), newer)
        XCTAssertEqual(copy.relatedTaskIDs, newer.relatedTaskIDs)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        XCTAssertEqual(copy.displayMeeting?.discussion, "Keep my edits")
    }

    func testBrokenActionLinkOnlyChangesByExplicitChoice() throws {
        let db = try store()
        let service = MeetingService(database: db)
        let plan = try service.preview(sample())
        let action = plan.rows[0].id
        let saved = try service.apply(plan, creating: [action])
        try db.delete(WorkItem.self, id: saved.tasks[0].id)
        let reopened = try service.preview(MeetingDraft(note: saved.note))
        XCTAssertFalse(reopened.rows.contains { $0.id == action })
        let replacement = WorkItem(title: "Update the cover")
        try db.storeTask(replacement)
        let repaired = try service.link(action, in: saved.note, to: replacement)
        XCTAssertEqual(repaired.relatedTaskIDs, [replacement.id])
        XCTAssertEqual(repaired.displayMeeting?.actions[0].title, "Proof the cover")
        XCTAssertThrowsError(try service.link(action, in: saved.note, to: nil))
        let unlinked = try service.link(action, in: repaired, to: nil)
        XCTAssertEqual(MeetingDraft(note: unlinked).pending.count, 2)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testUndoHonorsSubsequentLinksFromOtherMeetings() throws {
        let db = try store()
        let service = MeetingService(database: db)
        let plan = try service.preview(sample())
        let saved = try service.apply(plan, creating: Set(plan.rows.map(\.id)))
        let followUp = try service.save(sample())
        let linked = try service.link(try XCTUnwrap(followUp.displayMeeting?.actions.first?.id),
                                      in: followUp, to: saved.tasks[0])
        XCTAssertThrowsError(try service.undo(saved))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        XCTAssertEqual(try db.get(Note.self, id: saved.note.id), saved.note)
        try LibraryDocuments.delete(linked, in: db)
        var edited = saved.tasks[0]
        edited.duration = 90
        try db.storeTask(edited)
        XCTAssertThrowsError(try service.undo(saved))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
        XCTAssertEqual(try db.get(Note.self, id: saved.note.id), saved.note)
    }

    func testPortableArchiveSurvivesTravelAndMarkdownRemainsReadable() throws {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let db = try store()
        let service = MeetingService(database: db)
        let plan = try service.preview(sample())
        let saved = try service.apply(plan, creating: Set(plan.rows.map(\.id)))
        let text = try LibraryDocuments.markdown(saved.note)
        let plain = try LibraryDocuments.parse(text, filename: "Meeting.md")
        XCTAssertEqual(plain.body, saved.note.body)
        XCTAssertNil(plain.meeting)
        let archive = try ArchiveIO.export(.json, from: db)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let target = try store()
        let preview = try ArchiveIO.preview(archive, format: .json, in: target)
        XCTAssertEqual(preview.unresolvedLinks(in: [.notes]), 2)
        _ = try preview.merge()
        let moved = try XCTUnwrap(target.get(Note.self, id: saved.note.id))
        XCTAssertEqual(moved.body, saved.note.body)
        XCTAssertEqual(moved.displayMeeting?.day, try date("2027-03-14"))
        XCTAssertEqual(moved.displayMeeting?.actions[0].deadline, try date("2027-03-16"))
        XCTAssertEqual(moved.relatedTaskIDs, saved.tasks.map { $0.id })
    }

    func testInvalidDataAndBodyEditsNeverProduceInteractiveActions() throws {
        let service = try MeetingService(database: store())
        var draft = try sample()
        var note = try service.save(draft)
        note.body += "\nNew text"
        XCTAssertNil(note.meeting)
        note.meeting = draft.meeting
        XCTAssertNil(note.displayMeeting)
        XCTAssertThrowsError(try service.save(MeetingDraft(note: note)))
        draft.meeting.actions = [draft.meeting.actions[0], draft.meeting.actions[0]]
        XCTAssertThrowsError(try draft.meeting.validate())
        draft.meeting.actions = [MeetingAction(title: " ")]
        XCTAssertThrowsError(try draft.meeting.validate())
    }
}
