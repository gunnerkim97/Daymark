#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func reminderChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("review.sqlite"))
        let read = try Database(url: db.url)
        let local = Workspace(database: db)
        let project = Project(name: "Journal")
        try db.save(project)
        local.tick()
        local.reload()
        let choices = ReminderFixture.lists()
        let source = try ReminderFixture.records()
        let reader = FixtureReminderReader(choices: choices, content: [choices[0].id: source])
        let flow = ReminderFlow(projectID: project.id, reader: reader)
        let parent = NSSize(width: 610, height: 555)
        let sheet = ReminderCopySheet(flow: flow, parent: parent).environmentObject(local).tint(.brand)
        let host = NSHostingView(rootView: sheet)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.workspace = local
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        try expect(await reader.listRequests == 0, "Opening the copy sheet does not request Reminders access")
        try expect(try read.all(WorkItem.self).isEmpty, "The welcome step leaves Tasks unchanged")
        func settle() async throws {
            for _ in 0..<80 {
                if !flow.busy { break }
                try await Task.sleep(for: .milliseconds(60))
            }
            guard !flow.busy else { throw DaymarkError("Timed out waiting for the synthetic Reminders reader.") }
            try await Task.sleep(for: .milliseconds(180))
            if host.bounds.size != host.fittingSize {
                panel.setContentSize(host.fittingSize)
                try await Task.sleep(for: .milliseconds(150))
            }
            host.layoutSubtreeIfNeeded()
        }
        func press(_ x: CGFloat, _ top: CGFloat) async throws {
            try await click(panel, x: x, y: host.bounds.height - top)
            try await settle()
        }

        var existing = WorkItem(title: "Check print quantities")
        existing.createdAt = Date(timeIntervalSince1970: 1_800_000_000)
        try read.storeTask(existing)
        try await press(492, 434)
        try expect(await reader.listRequests == 1, "The explicit list button requests available lists")
        try expect(await reader.opened.isEmpty, "List names do not fetch private reminder contents")
        try await press(130, 88)
        try expect(await reader.opened == [choices[0].id], "Opening one list reads only that list")
        guard case .review(_, let initial) = flow.stage else { throw DaymarkError("Expected a reminder preview.") }
        try expect(initial.rows.count == source.count && flow.selected.isEmpty, "Reminder selection starts empty")
        try await press(370, 117)
        try expect(flow.timing == .planned, "The compact date picker chooses a planned day")
        try await press(143, 235)
        try expect(flow.selected == [source[0].id], "A reminder title toggles that row alone")
        try await press(145, 184)
        try await press(230, 184)
        try expect(flow.selected == [source[0].id], "Changing preview filters keeps hidden selections")
        try await press(59, 184)
        try await press(48, 435)
        try expect(flow.selected.count == 5 && !flow.selected.contains(source[3].id), "Select new skips matching task titles")
        try await press(117, 435)
        try expect(flow.selected.isEmpty, "Clear all removes every reminder choice")
        try await press(43, 235)
        try expect(flow.selected == [source[0].id], "A native checkbox toggles its reminder")
        try await key(panel, "\r", code: 36, flags: [])
        try await settle()
        try expect(try read.all(WorkItem.self) == [existing], "Return alone cannot copy reminders")

        let changed = try ReminderCandidate(identifier: "interview", title: "Changed after review")
        var revised = source
        revised[0] = changed
        await reader.replace(list: choices[0].id, with: revised)
        try await press(483, 472)
        try expect(flow.issue != nil, "Rechecking the selected Reminders list blocks edits made since review")
        try expect(try read.all(WorkItem.self) == [existing], "A stale reminder makes no partial changes")
        try await press(532, 36)
        try expect(flow.selected.isEmpty && flow.issue == nil && flow.cleared == 1,
                   "Refreshing explains which selections changed")
        await reader.replace(list: choices[0].id, with: source)
        try await press(532, 36)
        try await press(142, 235)
        try await key(panel, "\r", code: 36, flags: .command)
        try await settle()
        guard case .receipt(let saved) = flow.stage else { throw DaymarkError("Expected a reminder receipt.") }
        let copied = try read.get(WorkItem.self, id: source[0].id)
        try expect(saved.tasks.count == 1 && copied?.title == source[0].title, "Command Return copies exactly the selected reminder")
        try expect(copied?.day == source[0].day && copied?.deadline == nil && copied?.minute == nil &&
                   copied?.projectID == project.id, "The reviewed project and planned day reach Tasks without a time block")
        try await press(67, host.bounds.height - 32)
        try expect(try flow.didUndo && read.all(WorkItem.self) == [existing], "Undo removes only the new task")

        let cancelled = ReminderFlow(reader: reader, stage: .review(choices[0], initial), selected: [source[0].id])
        await reader.delayNextRead()
        cancelled.copy(local)
        try await Task.sleep(for: .milliseconds(110))
        cancelled.cancelRead()
        try await Task.sleep(for: .milliseconds(175))
        try expect(try !cancelled.busy && read.all(WorkItem.self) == [existing],
                   "Closing during confirmation cancels the pending fetch without a write")

        let fresh = ReminderFlow(reader: reader, stage: .review(choices[0], initial), selected: [source[0].id])
        fresh.copy(local)
        for _ in 0..<75 where fresh.busy { try await Task.sleep(for: .milliseconds(60)) }
        guard case .receipt(let receipt) = fresh.stage else { throw DaymarkError("Expected another reminder receipt.") }
        var revisedTask = receipt.tasks[0]
        revisedTask.title = "Edited in another window"
        try read.storeTask(revisedTask)
        fresh.open(revisedTask.id, in: local)
        guard case .task(let opened, let isNew, _) = local.modal else { throw DaymarkError("The selected copy did not open.") }
        try expect(!isNew && opened.title == revisedTask.title && opened.id == revisedTask.id,
                   "Opening a receipt row resolves the exact latest task")
        local.modal = nil
        try read.delete(WorkItem.self, id: revisedTask.id)
        fresh.open(revisedTask.id, in: local)
        try expect(fresh.issue != nil && local.modal == nil, "A deleted copy cannot reopen as a new task")
        let again = ReminderFlow(reader: reader)
        local.prefs.disabled.insert(.tasks)
        let before = await reader.listRequests
        again.chooseList(local)
        try await Task.sleep(for: .milliseconds(120))
        try expect(await reader.listRequests == before, "Turning off Tasks prevents a new list request")
        local.prefs.disabled.remove(.tasks)
        await reader.deny()
        again.chooseList(local)
        try await Task.sleep(for: .milliseconds(250))
        try expect(again.issue != nil, "A denied fixture reader provides actionable permission guidance")
        let revoked = ReminderFlow(reader: reader, stage: .review(choices[0], initial), selected: [source[0].id])
        revoked.copy(local)
        for _ in 0..<75 where revoked.busy { try await Task.sleep(for: .milliseconds(60)) }
        guard case .welcome = revoked.stage else { throw DaymarkError("Revoked access left pending reminders on screen.") }
        try expect(revoked.issue != nil && revoked.selected.isEmpty, "Revoking Reminders access clears the pending review")
        try expect(try read.all(WorkItem.self) == [existing], "A denied request leaves the workspace unchanged")

        panel.orderOut(nil)
        local.go(.tasks, id: project.id)
        try await reminderSearch(local)
        guard case .copyReminders(let chosen) = local.modal else { throw DaymarkError("Search did not find the Reminders command.") }
        try expect(chosen == project.id, "Search opens Reminders with the active project")
        local.modal = nil
        local.prefs.disabled.insert(.projects)
        try await reminderSearch(local)
        guard case .copyReminders(let hidden) = local.modal else { throw DaymarkError("Search lost the Reminders command.") }
        try expect(hidden == nil, "A hidden project cannot become the implicit destination")
        local.modal = nil
        local.prefs.disabled.insert(.tasks)
        try await reminderSearch(local)
        try expect(local.modal == nil, "Turning off Tasks hides the Reminders search action")
    }

    private func reminderSearch(_ workspace: Workspace) async throws {
        let palette = CommandPalette(initial: "Copy from Reminders").environmentObject(workspace)
        let host = NSHostingView(rootView: palette)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.workspace = workspace
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(425))
        func editor(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            for child in view.subviews { if let match = editor(child) { return match } }
            return nil
        }
        guard let field = editor(host) else { throw DaymarkError("Expected a search field.") }
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(450))
    }
}
#endif
