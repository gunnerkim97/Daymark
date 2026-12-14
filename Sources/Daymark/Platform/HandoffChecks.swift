#if DEBUG
import SwiftUI
import AppKit
import DaymarkCore

extension InteractionChecks {
    func handoffChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try Database(url: directory.appendingPathComponent("bookmarks.sqlite"))
        let read = try Database(url: db.url)
        let service = HandoffService(database: read)
        let local = Workspace(database: db)
        local.tick()
        let sample = try HandoffFixture.install(local)
        let id = sample.task.id
        let before = try read.get(WorkItem.self, id: id)

        func panel<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand))
            let window = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.workspace = local
            window.contentView = content
            window.setFrameOrigin(NSPoint(x: -13000, y: -13000))
            window.orderBack(nil)
            try await Task.sleep(for: .milliseconds(440))
            return window
        }

        let badge = try await panel(HandoffBadge(width: 952).frame(width: 130, height: 44))
        defer { badge.orderOut(nil) }
        try await click(badge, x: 64, y: 22)
        guard case .handoff(nil) = local.modal else { throw DaymarkError("Bookmark badge missed the collection.") }
        local.modal = nil
        local.prefs.disabled.insert(.tasks)
        try await Task.sleep(for: .milliseconds(160))
        try await click(badge, x: 64, y: 22)
        try expect(local.modal == nil, "Disabling Tasks hides the bookmark action")
        local.prefs.disabled.remove(.tasks)
        badge.orderOut(nil)

        let detail = try await panel(HandoffSheet(taskID: nil))
        defer { detail.orderOut(nil) }
        for (target, module, y) in [(sample.note.id, ModuleID.library, CGFloat(201)), (sample.question.id, .research, 160),
                                     (sample.run.id, .agents, 119)] {
            try await click(detail, x: 172, y: y)
            try expect(local.page == module && local.selection == target, "Bookmark opens exact \(module.title) record")
        }
        local.prefs.disabled.insert(.library)
        try await Task.sleep(for: .milliseconds(190))
        try await click(detail, x: 172, y: 201)
        try expect(local.page == .agents && local.selection == sample.run.id, "Disabled Library does not reveal or open a bookmarked note")
        local.prefs.disabled.remove(.library)
        try await click(detail, x: 400, y: 31)
        try expect(local.page == .focus && local.selection == id && local.currentSession == nil, "Bookmark selects Focus without starting a timer")
        try await click(detail, x: 495, y: 31)
        guard case .task(let opened, false, _) = local.modal, opened.id == id else { throw DaymarkError("Bookmark missed the original task.") }
        local.modal = nil
        try expect(try read.get(WorkItem.self, id: id) == before && service.bookmark(for: id) == sample.mark,
                   "Returning through all bookmark links leaves task and bookmark unchanged")
        let chosen = HandoffFocusHint.steps(in: sample.task, stepID: sample.task.steps[2].id)
        try expect(chosen.map(\.id) == [sample.task.steps[2].id, sample.task.steps[1].id],
                   "Focus can preview a later bookmarked step first")

        try await click(detail, x: 508, y: 460)
        try await click(detail, x: 465, y: 253)
        // The picker loads its catalog asynchronously before laying out the rows.
        try await Task.sleep(for: .milliseconds(550))
        try await click(detail, x: 163, y: 190)
        try await key(detail, "\r", code: 36, flags: .command)
        try await key(detail, "\r", code: 36, flags: [])
        try expect(try service.bookmark(for: id) == sample.mark, "Keeping link choices and pressing Return leave a draft")
        try await key(detail, "s", code: 1, flags: .command)
        for _ in 0..<30 where try service.bookmark(for: id) == sample.mark {
            try await Task.sleep(for: .milliseconds(60))
        }
        let saved = try service.bookmark(for: id)
        try expect(saved?.links.count == 4 && saved?.nextAction == sample.mark.nextAction && saved?.stepID == sample.mark.stepID,
                   "Command-S updates only the selected bookmark links")
        local.undoNotice()
        try expect(try service.bookmark(for: id) == sample.mark, "Undo restores the prior comparison point")
        detail.orderOut(nil)

        local.go(.focus, id: id)
        let focus = try await panel(FocusPage().frame(width: 895, height: 560))
        defer { focus.orderOut(nil) }
        try await click(focus, x: 645, y: 392)
        guard case .handoff(let selected) = local.modal, selected == id else {
            throw DaymarkError("The Focus action did not open its exact bookmark.")
        }
        local.modal = nil
        try await click(focus, x: 794, y: 477)
        guard case .handoff(let selected) = local.modal, selected == id else {
            throw DaymarkError("The Focus bookmark button missed its task.")
        }
        local.modal = nil
        try expect(local.currentSession == nil, "Opening a bookmark from Focus leaves the clock idle")
        focus.orderOut(nil)

        let clear = try await panel(HandoffSheet(taskID: id))
        defer { clear.orderOut(nil) }
        try await click(clear, x: 74, y: 31)
        try expect(try service.bookmark(for: id) == sample.mark, "Clear waits for confirmation")
        try await click(clear, x: 510, y: 31)
        try expect(try service.bookmark(for: id) == nil && read.get(WorkItem.self, id: id) == before,
                   "Clearing a bookmark leaves the task unchanged")
        local.undoNotice()
        try expect(try service.bookmark(for: id) == sample.mark, "Undo restores a cleared bookmark")
        clear.orderOut(nil)
        local.deleteTask(sample.task)
        try expect(try service.bookmark(for: id) == nil && read.get(WorkItem.self, id: id) == nil,
                   "Deleting a task removes its bookmark")
        local.undoNotice()
        try expect(try service.bookmark(for: id) == sample.mark && read.get(WorkItem.self, id: id) == before,
                   "Undo restores the task and its original bookmark")

        let newTask = WorkItem(title: "Write the closing line")
        try db.storeTask(newTask)
        local.reload()
        let menu = try await panel(HandoffMenuAction(task: newTask).frame(width: 175, height: 40))
        defer { menu.orderOut(nil) }
        try await click(menu, x: 87, y: 20)
        guard case .handoff(let created) = local.modal, created == newTask.id else {
            throw DaymarkError("A task menu opened the wrong bookmark draft.")
        }
        menu.orderOut(nil)
        func editor(_ root: NSView) -> NSTextView? {
            if let field = root as? NSTextView { return field }
            for child in root.subviews { if let result = editor(child) { return result } }
            return nil
        }
        let draft = try await panel(HandoffSheet(taskID: newTask.id))
        defer { draft.orderOut(nil) }
        guard let view = draft.contentView, let input = editor(view) else { throw DaymarkError("No bookmark field.") }
        input.insertText("마지막 문장 확인", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(220))
        try expect(try service.bookmark(for: newTask.id) == nil, "Typing a bookmark leaves all saved work alone")
        try await key(draft, "s", code: 1, flags: .command)
        try expect(try service.bookmark(for: newTask.id)?.nextAction == "마지막 문장 확인",
                   "The bookmark editor saves Korean text for the chosen task")
        local.undoNotice()
        try expect(try service.bookmark(for: newTask.id) == nil, "Undo removes only the new bookmark")
        draft.orderOut(nil)

        // An older focus session can be edited after a recent one. The
        // suggested next action follows session time, independent of write order.
        let history = FocusService(database: db)
        for (offset, cue) in [(-1800, "Print two proofs"), (-3600, "Finish the old version")] {
            let start = Date(timeIntervalSince1970: floor(local.now.timeIntervalSince1970) + Double(offset))
            var session = FocusSession(task: newTask, minutes: 10, now: start)
            session.finish(at: start.addingTimeInterval(600))
            try db.save(session)
            try history.mark(session, text: cue)
        }
        local.reload()
        let cue = try await panel(HandoffSheet(taskID: newTask.id))
        defer { cue.orderOut(nil) }
        try await click(cue, x: 487, y: 460)
        guard let content = cue.contentView else { throw DaymarkError("Missing bookmark panel.") }
        try expect(editor(content)?.string == "Print two proofs", "The latest focus session supplies the next action")
        try expect(try service.bookmark(for: newTask.id) == nil, "Using a focus note leaves a draft")
        cue.orderOut(nil)

        let stale = try await panel(HandoffSheet(taskID: id))
        defer { stale.orderOut(nil) }
        try await click(stale, x: 507, y: 460)
        try service.save(task: sample.task, replacing: sample.mark, next: "Changed by another client")
        try await key(stale, "s", code: 1, flags: .command)
        try expect(try service.bookmark(for: id)?.nextAction == "Changed by another client", "A stale editor cannot overwrite a new bookmark")
    }
}
#endif
