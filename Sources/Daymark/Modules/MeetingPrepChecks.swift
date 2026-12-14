#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

struct MeetingPrepFixture: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        let task = model.tasks.first { !$0.isDone }
        let input = MeetingPrep(question: task == nil ? "" : "Which photographs should open the first edition?",
                                projectID: task?.projectID, taskIDs: task.map { [$0.id] } ?? [],
                                noteIDs: Array(model.items(Note.self).filter { $0.decision == nil }.prefix(1).map(\.id)))
        MeetingPrepView(draft: MeetingDraft(day: model.now), input: .constant(input), back: {}, accept: { _ in })
            .padding(20).frame(width: 568, height: 504).background(.canvas)
    }
}

extension InteractionChecks {
    func meetingPrepChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview window") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("prep.sqlite"))
        let local = Workspace(database: db)
        let task = WorkItem(title: "Review the paper samples")
        try db.storeTask(task)
        let note = Note(title: "견적서")
        try db.save(note)
        let decisions = DecisionService(database: db)
        var choice = DecisionDraft()
        choice.topic = "Paper"
        choice.title = "Try a matte surface"
        choice.rationale = "Less glare"
        let prior = try decisions.apply(decisions.preview(choice)).note
        local.reload()
        var draft = MeetingDraft(day: Planner().addingDays(1, to: local.now))
        draft.title = "Edition review"
        let host = NSHostingView(rootView: MeetingEditor(draft: draft).environmentObject(local).foregroundStyle(.ink).tint(.brand))
        func mount(_ host: NSView) -> SnapshotWindow {
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            return panel
        }
        let panel = mount(host)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(390))
        try await key(panel, "g", code: 5, flags: [.command, .option])
        try await click(panel, x: 100, y: 504 - 112)
        func editor(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            for child in view.subviews { if let match = editor(child) { return match } }
            return nil
        }
        guard let field = (panel.firstResponder as? NSTextView) ?? editor(host) else { throw DaymarkError("Expected the decision question") }
        let question = "어떤 종이를 사용할까요?"
        field.insertText(question, replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(250))
        try await click(panel, x: 102, y: 504 - 250)
        try await click(panel, x: 158, y: 504 - 205)
        try await click(panel, x: 102, y: 504 - 250)
        try await click(panel, x: 275, y: 504 - 205)
        try await click(panel, x: 102, y: 504 - 250)
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(try db.get(Note.self, id: draft.id) == nil, "Review a timed agenda without creating a meeting")
        try await key(panel, "\u{1b}", code: 53, flags: [])
        try await key(panel, "\r", code: 36, flags: .command)
        try await key(panel, "\r", code: 36, flags: [])
        try expect(try db.get(Note.self, id: draft.id) == nil, "Insert the agenda into a draft without saving")
        try await key(panel, "s", code: 1, flags: .command)
        let restart = try Database(url: db.url)
        guard let saved = try restart.get(Note.self, id: draft.id), let meeting = saved.displayMeeting else {
            throw DaymarkError("Expected a prepared meeting after Command-S")
        }
        try expect(meeting.day == draft.meeting.day && meeting.agenda.contains(question), "Save the question and exact meeting day")
        try expect(saved.relatedTaskIDs == [task.id] && meeting.actions.isEmpty, "Keep selected work separate from follow-up actions")
        try expect(saved.links == [prior.id, note.id], "Retain exact decision and reading references after leaving review")
        try expect(local.selection == saved.id && local.page == .library, "Open the saved agenda in Library")
        guard let links = meeting.preparation else { throw DaymarkError("Missing agenda links") }
        var action = false
        var reading: UUID?
        let context = MeetingPrepContext(note: saved, links: links, select: { reading = $0 }, addAction: { action = true })
        let detail = NSHostingView(rootView: context.environmentObject(local).frame(width: 504)
            .frame(width: 568, height: 504, alignment: .topLeading))
        let reader = mount(detail)
        defer { reader.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(370))
        try await click(reader, x: 427, y: detail.bounds.height - 25)
        try expect(action, "Start a follow-up from the prepared note")
        try await click(reader, x: 108, y: detail.bounds.height - 59)
        if case .task(let selected, _, _) = local.modal {
            try expect(selected.id == task.id, "A task chip opens the exact task")
        } else { throw DaymarkError("Expected a task from a prepared agenda") }
        local.modal = nil
        local.prefs.disabled.insert(.tasks)
        try await Task.sleep(for: .milliseconds(350))

        try await click(reader, x: 108, y: detail.bounds.height - 59)
        try expect(reading == prior.id && local.modal == nil, "With Tasks off, the same row opens the exact decision")
    }
}
#endif
