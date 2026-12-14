import XCTest
@testable import DaymarkCore

final class PeopleTests: XCTestCase {
    private var today: Date { TaskCapture.date("2026-12-14")! }
    private func day(_ delta: Int) -> Date { Planner().addingDays(delta, to: today) }
    private func workspace() throws -> Database {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return try Database(url: path.appendingPathComponent("people.sqlite"))
    }

    func testDistinctPeoplePerDayPreservesOverdueAndTwoDirections() throws {
        var ada = PersonRecord(name: "Ada", nextContact: day(0))
        ada.followUps = [.init("Draft", direction: .promised, due: day(-1)),
                         .init("Proof", direction: .waiting, due: day(0)),
                         .init("Film", direction: .promised, due: day(2))]
        var bee = PersonRecord(name: "Bee", nextContact: day(2))
        bee.followUps = [.init("Read", direction: .waiting)]
        let board = PeopleReport(people: [bee, ada], now: day(0))
        XCTAssertEqual(board.due.map(\.id), [ada.id])
        XCTAssertEqual(board.days.map(\.count), [1,0,2,0,0,0,0])
        XCTAssertEqual(board.rows(on: day(2)).map(\.id), [ada.id, bee.id])
        XCTAssertEqual(board.rows[0].signals(on: today, today: today).count, 3)
        XCTAssertEqual(board.rows[0].first?.reason, .promised)
        XCTAssertEqual(board.rows[1].waiting, 1)
        XCTAssertEqual(PeopleReport(people: [bee, ada], now: day(2)).due.count, 2)
        ada.followUps[0].resolve(true, now: today)
        XCTAssertEqual(PeopleReport(people: [ada], now: today).rows[0].promised, 1)
    }

    func testFiltersUseTheDateAndDirectionShownOnEachCard() throws {
        var a = PersonRecord(name: "First", role: "Editor")
        a.followUps = [.init("Late promise", direction: .promised, due: day(-4)),
                       .init("Later response", direction: .waiting, due: day(2))]
        var b = PersonRecord(name: "Second", role: "Editor", nextContact: day(1))
        b.followUps = [.init("Immediate response", direction: .waiting, due: today)]
        var c = PersonRecord(name: "Third", nextContact: day(-6))
        c.followUps = [.init("Undated response", direction: .waiting)]
        let report = PeopleReport(people: [a,b,c], now: today)
        XCTAssertEqual(report.matching(.all).map(\.id), [c.id,a.id,b.id])
        XCTAssertEqual(report.matching(.waiting).map(\.id), [b.id,a.id,c.id])
        XCTAssertEqual(report.matching(.waiting, query: "editor").map(\.id), [b.id,a.id])
        XCTAssertEqual(report.matching(.promised).map(\.id), [a.id])
        let due = try XCTUnwrap(report.matching(.due, on: day(2)).first)
        XCTAssertEqual(due.signal(in: .due, on: day(2), today: today)?.reason, .waiting)
        XCTAssertNil(report.matching(.waiting).last?.signal(in: .waiting, on: today, today: today))
    }

    func testCadenceTracksMostRecentConversationAndRespectsSpecificNextDay() throws {
        var person = PersonRecord(name: "Summer", cadence: 7, nextContact: day(2), added: day(-10))
        try person.log(.init(day: day(-1), channel: .email), now: today)
        XCTAssertEqual(person.nextDate(), day(2))
        try person.log(.init(day: day(2), channel: .call), now: day(2))
        XCTAssertNil(person.nextContact)
        XCTAssertEqual(person.nextDate(), day(9))
        try person.log(.init(day: day(-1), channel: .meeting), now: day(2))
        XCTAssertEqual(person.nextDate(), day(9))
        XCTAssertEqual(person.recentFirst.first?.channel, .call)
        XCTAssertThrowsError(try person.log(.init(day: day(3), channel: .message), now: today))
        person.conversations = []
        XCTAssertEqual(person.nextDate(), day(-3))
    }

    func testMeetingDraftUsesOnlySelectedOpenFollowUps() throws {
        var person = PersonRecord(name: "Yun", role: "PRIVATE", context: "PRIVATE")
        try person.log(.init(day: today, channel: .meeting, text: "PRIVATE"), now: today)
        let open = PersonRecord.FollowUp("Show mockup", direction: .promised)
        var done = PersonRecord.FollowUp("PRIVATE", direction: .waiting)
        done.resolve(true)
        person.followUps = [open, .init("PRIVATE", direction: .waiting), done]
        let draft = try person.draftMeeting(selected: [open.id], named: false, day: today)
        XCTAssertEqual(draft.title, "Meeting")
        XCTAssertTrue(draft.meeting.agenda.contains("Show mockup"))
        XCTAssertFalse(draft.meeting.markdown.contains("PRIVATE"))
        XCTAssertTrue(draft.links.isEmpty)
        XCTAssertTrue(draft.meeting.actions.isEmpty)
        XCTAssertThrowsError(try person.draftMeeting(selected: [done.id], named: true, day: today))
    }

    func testCreateAndUndoLinkedTaskRequiresUnchangedSnapshot() throws {
        let db = try workspace()
        let other = try Database(url: db.url)
        let service = PeopleService(database: db)
        var person = PersonRecord(name: "June", context: "Do not copy")
        let item = PersonRecord.FollowUp("Ship proof", direction: .promised, due: day(3))
        person.followUps = [item]
        try service.save(person, replacing: nil)
        let receipt = try service.makeTask(for: item.id, in: person)
        let task = try XCTUnwrap(receipt.createdTask)
        XCTAssertEqual(try other.get(WorkItem.self, id: task.id)?.deadline, day(3))
        XCTAssertNil(task.day)
        XCTAssertTrue(task.notes.isEmpty)
        XCTAssertEqual(try other.get(PersonRecord.self, id: person.id)?.followUps.first?.taskID, task.id)
        XCTAssertThrowsError(try service.makeTask(for: item.id, in: person))
        try service.undo(receipt)
        XCTAssertTrue(try other.all(WorkItem.self).isEmpty)
        XCTAssertEqual(try other.get(PersonRecord.self, id: person.id), person)
        let later = try service.makeTask(for: item.id, in: person)
        var changed = try XCTUnwrap(later.createdTask)
        changed.notes = "Saved elsewhere"
        try other.storeTask(changed)
        XCTAssertThrowsError(try service.undo(later))
        XCTAssertEqual(try db.get(PersonRecord.self, id: person.id), later.after)
        XCTAssertEqual(try db.get(WorkItem.self, id: changed.id)?.notes, "Saved elsewhere")
    }

    func testExistingTitlesAndNewLinksProtectBothPeople() throws {
        let db = try workspace()
        let service = PeopleService(database: db)
        var person = PersonRecord(name: "A")
        let follow = PersonRecord.FollowUp("Send proof", direction: .promised)
        person.followUps = [follow]
        try service.save(person, replacing: nil)
        try db.storeTask(WorkItem(title: "Send PROOF"))
        XCTAssertThrowsError(try service.makeTask(for: follow.id, in: person))
        let receipt = try service.makeTask(for: follow.id, in: person, allowDuplicate: true)
        let task = try XCTUnwrap(receipt.createdTask)
        var second = PersonRecord(name: "B")
        second.taskIDs = [task.id]
        try service.save(second, replacing: nil)
        XCTAssertThrowsError(try service.undo(receipt))
        XCTAssertNotNil(try db.get(WorkItem.self, id: task.id))
        XCTAssertEqual(try db.get(PersonRecord.self, id: person.id), receipt.after)
        try service.remove(second)
        XCTAssertNotNil(try db.get(WorkItem.self, id: task.id))
        try service.undo(receipt)
        XCTAssertNil(try db.get(WorkItem.self, id: task.id))
    }

    func testConcurrentEditAndDeleteCannotUndoOtherWriter() throws {
        let db = try workspace()
        let first = PeopleService(database: db)
        let other = PeopleService(database: try Database(url: db.url))
        let one = PersonRecord(name: "Min")
        let initial = try first.save(one, replacing: nil)
        var two = one
        two.context = "Changed"
        try other.save(two, replacing: one)
        XCTAssertThrowsError(try first.remove(one))
        XCTAssertThrowsError(try first.undo(initial))
        let deletion = try other.remove(two)
        try first.save(one, replacing: nil)
        XCTAssertThrowsError(try other.undo(deletion))
        XCTAssertEqual(try db.get(PersonRecord.self, id: one.id), one)
    }

    func testArchiveIncludesPrivateSectionOnlyWhenChosenAndRepairsMissingLinks() throws {
        let db = try workspace()
        let task = WorkItem(title: "Attached")
        let note = Note(title: "Background")
        try db.storeTask(task)
        try db.save(note)
        var person = PersonRecord(name: "Yuna", context: "PRIVATE_PERSON_CONTEXT")
        person.taskIDs = [task.id]
        person.noteIDs = [note.id]
        try person.log(.init(day: today, channel: .email, text: "PRIVATE_CONVERSATION"), now: today)
        try PeopleService(database: db).save(person, replacing: nil, now: today)
        let snapshot = try ArchiveIO.workspace(in: db)
        XCTAssertEqual(Set(snapshot.missingSections(in: [.people])), Set([.tasks, .notes]))
        XCTAssertEqual(snapshot.unresolvedLinks(in: [.people]), 2)
        let filtered = try snapshot.data(sections: [.tasks,.notes])
        XCTAssertFalse(String(decoding: filtered, as: UTF8.self).contains("PRIVATE_"))
        let dest = try workspace()
        try ArchiveIO.preview(snapshot.data(), format: .json, in: dest).merge(sections: [.people])
        XCTAssertTrue(try dest.all(Note.self).isEmpty)
        XCTAssertEqual(try dest.get(PersonRecord.self, id: person.id), person)
        let path = db.url.deletingLastPathComponent().appendingPathComponent("backup.sqlite")
        _ = try BackupFiles.save(from: db, to: path)
        let recovered = try workspace()
        try ArchiveIO.preview(Data(contentsOf: path), format: .sqlite, in: recovered).merge()
        XCTAssertEqual(try recovered.get(PersonRecord.self, id: person.id), person)
        XCTAssertEqual(try recovered.get(Note.self, id: note.id)?.title, "Background")
    }

    func testReviewMeetingActionsWithExplicitDirectionAndOptionalTaskLinks() throws {
        let db = try workspace()
        let service = PeopleService(database: db)
        var person = PersonRecord(name: "Studio", context: "PRIVATE")
        var draft = MeetingDraft(day: today)
        draft.title = "Editorial review"
        draft.meeting.discussion = "PRIVATE DISCUSSION"
        let proof = MeetingAction(title: "Send layouts", owner: "Not a direction", deadline: day(2))
        let review = MeetingAction(title: "Review paper", owner: "Studio")
        let skip = MeetingAction(title: "Another action")
        draft.meeting.actions = [proof, review, skip]
        let meetings = MeetingService(database: db)
        let receipt = try meetings.apply(meetings.preview(draft), creating: [proof.id])
        let note = receipt.note
        let task = try XCTUnwrap(receipt.tasks.first)
        XCTAssertThrowsError(try PeopleMeetingPlan(person: person, note: note, tasks: []))
        person.noteIDs.append(note.id)
        try service.save(person, replacing: nil)
        let plan = try PeopleMeetingPlan(person: person, note: note, tasks: [task])
        XCTAssertTrue(plan.rows[0].mayLink)
        XCTAssertThrowsError(try service.collect(plan, choices: [:]))
        XCTAssertThrowsError(try service.collect(plan, choices: [proof.id: .waiting], linking: [review.id]))
        let change = try service.collect(plan, choices: [proof.id: .waiting, review.id: .promised], linking: [proof.id])
        var after = try XCTUnwrap(change.after)
        XCTAssertEqual(after.followUps.map(\.direction), [.waiting, .promised])
        XCTAssertEqual(after.followUps.map(\.title), ["Send layouts", "Review paper"])
        XCTAssertEqual(after.followUps[0].taskID, task.id)
        XCTAssertEqual(after.followUps[0].due, day(2))
        XCTAssertEqual(after.followUps[0].meetingSource?.actionID, proof.id)
        XCTAssertTrue(after.conversations.isEmpty)
        let again = try PeopleMeetingPlan(person: after, note: note, tasks: [task])
        XCTAssertEqual(again.rows.map(\.status), [.tracked, .tracked, .available])
        XCTAssertThrowsError(try service.collect(again, choices: [proof.id: .waiting]))
        XCTAssertEqual(try db.get(Note.self, id: note.id), note)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
        after.unlinkNote(note.id)
        XCTAssertTrue(after.followUps.allSatisfy { $0.meetingSource == nil })
        XCTAssertEqual(after.followUps[0].taskID, task.id)
        try service.undo(change)
        XCTAssertEqual(try db.get(PersonRecord.self, id: person.id), person)
        let plain = try service.collect(plan, choices: [proof.id: .promised])
        XCTAssertNil(plain.after?.followUps.first?.taskID)
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testMeetingReviewRejectsStaleNoteAndTasksAndNeverSilentlyShortensTitles() throws {
        let db = try workspace()
        let service = PeopleService(database: db)
        let meeting = MeetingService(database: db)
        var draft = MeetingDraft(day: today)
        draft.title = "A meeting"
        let action = MeetingAction(title: "Get feedback")
        let repeated = MeetingAction(title: "GET  FEEDBACK")
        let duplicate = MeetingAction(title: "already Open")
        let long = MeetingAction(title: String(repeating: "A", count: 241))
        draft.meeting.actions = [action, repeated, duplicate, long]
        let result = try meeting.apply(meeting.preview(draft), creating: [action.id])
        var task = try XCTUnwrap(result.tasks.first)
        let note = result.note
        var person = PersonRecord(name: "Editor")
        person.noteIDs = [note.id]
        person.followUps = [.init("Already open", direction: .waiting)]
        try service.save(person, replacing: nil)
        let plan = try PeopleMeetingPlan(person: person, note: note, tasks: [task])
        XCTAssertEqual(plan.rows.map(\.status), [.available, .available, .sameTitle, .tooLong])
        XCTAssertThrowsError(try service.collect(plan, choices: [action.id: .waiting, repeated.id: .waiting]))
        XCTAssertThrowsError(try service.collect(plan, choices: [long.id: .promised]))
        XCTAssertThrowsError(try service.collect(plan, choices: [duplicate.id: .promised]))
        task.title = "Changed elsewhere"
        try db.storeTask(task)
        XCTAssertThrowsError(try service.collect(plan, choices: [action.id: .waiting], linking: [action.id]))
        var edited = MeetingDraft(note: note)
        edited.meeting.discussion = "New context"
        try meeting.save(edited)
        XCTAssertThrowsError(try service.collect(plan, choices: [action.id: .promised]))
        XCTAssertEqual(try db.get(PersonRecord.self, id: person.id), person)
    }

    func testInvalidProfilesAndLinksRejectedBeforeAnyWrite() throws {
        let db = try workspace()
        let service = PeopleService(database: db)
        for bad in [PersonRecord(name: " "), PersonRecord(name: "Line\nbreak"),
                    PersonRecord(name: "Kim", cadence: 0), PersonRecord(name: "Kim", cadence: 366)] {
            XCTAssertThrowsError(try service.save(bad, replacing: nil))
        }
        var value = PersonRecord(name: "Kim")
        value.noteIDs = [UUID()]
        XCTAssertThrowsError(try service.save(value, replacing: nil))
        value.noteIDs = []
        let action = PersonRecord.FollowUp("Review", direction: .promised)
        value.followUps = [action,action]
        XCTAssertThrowsError(try service.save(value, replacing: nil))
        value.followUps = []
        value.conversations = [.init(day: day(1), channel: .email)]
        XCTAssertThrowsError(try service.save(value, replacing: nil, now: today))
        XCTAssertTrue(try db.all(PersonRecord.self).isEmpty)
    }
}
