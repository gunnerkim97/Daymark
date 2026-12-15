#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func peopleChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("people.sqlite"))
        let read = try Database(url: db.url)
        let local = Workspace(database: db)
        let today = Calendar.current.startOfDay(for: local.now)
        func date(_ count: Int) -> Date { Planner().addingDays(count, to: today) }
        let task = WorkItem(title: "Paper samples")
        var meeting = MeetingDraft(day: today)
        meeting.title = "Editorial review"
        let samples = MeetingAction(title: "Compare samples", owner: "Studio", deadline: date(1))
        meeting.meeting.actions = [samples]
        let note = try MeetingService(database: db).save(meeting)
        let proof = PersonRecord.FollowUp("Send the proof", direction: .promised, due: date(-1))
        let incoming = PersonRecord.FollowUp("Approve the cover", direction: .waiting, due: today)
        var person = PersonRecord(name: "Fixture author", context: "Privatecontext", cadence: 7, nextContact: today)
        try person.log(.init(day: date(-8), channel: .call, text: "Privatehistory"))
        person.followUps = [proof, incoming]
        let later = PersonRecord(name: "Later fixture", nextContact: date(2))
        try db.storeTask(task)
        try PeopleService(database: db).save(person, replacing: nil)
        try PeopleService(database: db).save(later, replacing: nil)
        local.reload()

        func current() throws -> PersonRecord? { try read.get(PersonRecord.self, id: person.id) }
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.alphaValue = 0
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(420))
            return panel
        }

        for width: CGFloat in [234, 304, 530, 920] {
            let wide = width >= 470
            let widget = try await host(PeopleWidget().frame(width: width, height: 196))
            defer { widget.orderOut(nil) }
            let chart = wide ? width * 0.42 : width
            try await click(widget, x: 31, y: wide ? 162 : 185)
            try expect(local.page == .people && local.location.section == .peopleDue && local.selectedDate == nil,
                       "People due count opens today including overdue at width \(width)")
            try await click(widget, x: chart * 1.5 / 7, y: wide ? 93 : 133)
            try expect(local.location.section == .peopleDue && local.selectedDate == date(1),
                       "An empty People column opens its exact day at width \(width)")
            try await click(widget, x: wide ? chart + 89 : 52, y: wide ? 125 : 67)
            try expect(local.selection == person.id && local.location.section == .main,
                       "People widget opens the exact overdue profile at width \(width)")
            try await click(widget, x: chart - 27, y: wide ? 162 : 185)
            try expect(local.location == Location(page: .people), "All people clears widget filters at width \(width)")
        }
        let directory = try await host(PeoplePage().frame(width: 520, height: 425))
        defer { directory.orderOut(nil) }
        try await click(directory, x: 78, y: 105)
        try expect(local.selection == person.id, "Compact People directory opens the first profile")
        try await click(directory, x: 493, y: 408)
        try expect(local.selection == later.id, "Compact People next button changes profiles")
        directory.orderOut(nil)

        let card = try await host(PeopleFollowUpCard(person: person, item: proof, today: today,
                                                     present: { _ in }).frame(width: 530, height: 89))
        defer { card.orderOut(nil) }
        try await click(card, x: 419, y: 44)
        guard let linked = try current()?.followUps.first?.taskID,
              let created = try read.get(WorkItem.self, id: linked) else { throw DaymarkError("Expected a new linked task.") }
        try expect(created.title == proof.title && created.deadline == proof.due && created.day == nil,
                   "Make task carries the promised title and deadline into the Inbox")
        local.undoNotice()
        try expect(try current() == person && read.get(WorkItem.self, id: linked) == nil, "Undo removes the task and its link together")
        try await click(card, x: 26, y: 44)
        try expect(try current()?.followUps.first?.resolvedAt != nil, "Resolve a promise from its circle")
        local.undoNotice()
        local.prefs.disabled.insert(.tasks)
        try await Task.sleep(for: .milliseconds(160))
        try await click(card, x: 419, y: 44)
        try expect(try current() == person && read.all(WorkItem.self).count == 1, "Turning Tasks off removes Make task")
        card.orderOut(nil)
        local.prefs.disabled.remove(.tasks)

        let editor = try await host(PeopleConversationEditor(person: person, original: nil, day: today))
        defer { editor.orderOut(nil) }
        try await key(editor, "s", code: 1, flags: .command)
        try expect(try current()?.nextDate() == date(7), "Saving a conversation restores the usual check-in interval")
        local.undoNotice()
        try expect(try current() == person, "Undo restores the check-in and previous conversation")
        editor.orderOut(nil)

        var draft: MeetingDraft?
        let prep = try await host(PeoplePreparation(person: person) { draft = $0 })
        defer { prep.orderOut(nil) }
        try await click(prep, x: 39, y: prep.frame.height - 178)
        try await key(prep, "\r", code: 36, flags: .command)
        try expect(draft?.title == "Meeting" && draft?.meeting.agenda == "### I promised\n- Send the proof",
                   "Meeting draft contains only the checked topic, without context or name")
        try expect(try read.all(Note.self).count == 1, "Preparing a meeting leaves the Library untouched")
        prep.orderOut(nil)

        let picker = try await host(PeopleLinkPicker(person: person, followUp: nil))
        defer { picker.orderOut(nil) }
        try await click(picker, x: 80, y: picker.frame.height - 150)
        try await key(picker, "\r", code: 36, flags: [])
        try expect(try current()?.taskIDs == [task.id], "Return saves the chosen task as a reference")
        local.undoNotice()
        picker.orderOut(nil)

        var withReferences = person
        withReferences.noteIDs = [note.id]
        withReferences.taskIDs = [task.id]
        try local.commitPerson(withReferences, replacing: person, message: "Links saved")
        var chosenPlan: PeopleMeetingPlan?
        let links = try await host(PeopleReferences(person: withReferences, present: { sheet in
            if case .meetingActions(let plan) = sheet { chosenPlan = plan }
        }).frame(width: 510, height: 145, alignment: .topLeading))
        defer { links.orderOut(nil) }
        try await click(links, x: 62, y: 119)
        guard case .task(let chosen, false, _) = local.modal, chosen.id == task.id else {
            throw DaymarkError("Expected to open the referenced task.")
        }
        local.modal = nil
        try await click(links, x: 393, y: 58)
        guard let plan = chosenPlan else { throw DaymarkError("Expected a meeting review.") }
        let actions = try await host(PeopleMeetingReview(plan: plan))
        defer { actions.orderOut(nil) }
        try await key(actions, "\r", code: 36, flags: .command)
        try expect(try current() == withReferences, "Meeting review starts with all actions skipped")
        try await click(actions, x: 242, y: actions.frame.height - 179)
        try await key(actions, "\r", code: 36, flags: .command)
        let addition = try current()?.followUps.first
        try expect(addition?.meetingSource?.actionID == samples.id && addition?.direction == .waiting &&
                   addition?.due == samples.deadline, "Collect the chosen incoming commitment and date")
        try expect(try read.get(Note.self, id: note.id) == note, "Collecting a meeting action preserves the source")
        local.undoNotice()
        actions.orderOut(nil)
        try await click(links, x: 62, y: 58)
        try expect(local.page == .library && local.selection == note.id, "People opens the exact referenced note")
        local.prefs.disabled.insert(.library)
        local.go(.dashboard)
        try await Task.sleep(for: .milliseconds(150))
        try await click(links, x: 62, y: 58)
        try expect(local.page == .dashboard, "A disabled Library hides its People links")
        local.prefs.disabled.remove(.library)
        links.orderOut(nil)

        var exported = Set<ArchiveSection>()
        let export = try ArchiveIO.workspace(in: db)
        let review = try await host(ArchiveExportReview(export: export, disabled: []) { exported = $0 })
        defer { review.orderOut(nil) }
        try await key(review, "\r", code: 36, flags: [])
        try expect(exported == [.tasks, .notes], "People and its history require explicit inclusion in workspace JSON")
        review.orderOut(nil)

        for query in [person.name, "Privatehistory", person.name] {
            local.go(.dashboard)
            local.modal = .search
            let search = try await host(CommandPalette(initial: query))
            defer { search.orderOut(nil) }
            try await click(search, x: 118, y: firstSearchResultY(in: search, model: local))
            if query == person.name && local.enabled(.people) {
                try expect(local.page == .people && local.selection == person.id, "Name search opens the exact profile")
            } else {
                try expect(local.page != .people, "Search hides conversation text and disabled profiles")
            }
            local.modal = nil
            if query == "Privatehistory" { local.prefs.disabled.insert(.people) }
        }
        var rejected = false
        do { try local.commitPerson(person, replacing: withReferences, message: "Profile changed") }
        catch { rejected = true }
        try expect(try rejected && current() == withReferences, "Disabling People preserves records and prevents editing")
    }
}
#endif
