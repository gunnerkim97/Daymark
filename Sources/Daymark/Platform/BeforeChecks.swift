#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func beforeChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, window.alphaValue == 0 else {
            throw DaymarkError("Use an invisible check fixture.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Checks.sqlite"))
        let local = Workspace(database: db)
        let service = BeforeService(database: db)
        let other = try Database(url: db.url)
        var panels = [SnapshotWindow]()
        defer { for panel in panels { panel.orderOut(nil) } }

        func record(_ panel: SnapshotWindow, _ name: String) throws {
            // Hidden windows may skip a layout pass when no image is requested.
            // The same click geometry must be ready in the combined suite.
            panel.contentView?.layoutSubtreeIfNeeded()
            guard ProcessInfo.processInfo.environment["DAYMARK_BEFORE_CHECKS"] == "1",
                  let path = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"],
                  let surface = panel.contentView, panel.alphaValue == 0, panel.frame.maxX < 0 else { return }
            guard let image = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) else {
                throw DaymarkError("Could not render an offscreen check.")
            }
            surface.cacheDisplay(in: surface.bounds, to: image)
            let url = URL(fileURLWithPath: path).appendingPathComponent("before-" + name + ".png")
            try image.representation(using: .png, properties: [:])?.write(to: url)
        }

        func host<V: View>(_ view: V, _ name: String) async throws -> SnapshotWindow {
            let content = view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let root = NSHostingView(rootView: content)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -15400, y: -15400))
            panel.orderBack(nil)
            panels.append(panel)
            try await Task.sleep(for: .milliseconds(430))
            try record(panel, name)
            return panel
        }

        func close(_ panel: SnapshotWindow) {
            panel.orderOut(nil)
            panel.contentView = nil
            panels.removeAll { $0 === panel }
        }

        func textField(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            for child in view.subviews {
                if let text = textField(child) { return text }
            }
            return nil
        }

        func type(_ phrase: String, into panel: SnapshotWindow) async throws {
            guard panel.alphaValue == 0, panel.frame.maxX < 0,
                  let surface = panel.contentView, let text = textField(surface) else {
                throw DaymarkError("Missing text field in the invisible check window.")
            }
            text.insertText(phrase, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
            try await Task.sleep(for: .milliseconds(330))
        }

        var previous = Preferences()
        previous.order.removeAll { $0 == .before }
        previous.hiddenWidgets.remove(.before)
        try db.save(previous)
        local.reload()
        let item = BoardItem(.before)
        try expect(local.prefs.order.contains(.before) && local.prefs.widgets == Preferences.firstBoard,
                   "Earlier dashboards gain the check module without either widget")
        try expect(FieldGuideTopic.matches("Before I start").first == .before,
                   "The field guide finds the exact new module")
        let empty = try await host(BeforeWidget(glance: true).frame(width: 234, height: 56), "empty")
        try await click(empty, x: 100, y: 26)
        try expect(local.page == .before && local.selection == nil, "Empty check Glance opens the starter")

        close(empty)

        let firstTask = TaskCapture("Review layout today #print").task
        try db.storeTask(firstTask)
        local.reload()
        guard let fresh = local.item(WorkItem.self, id: firstTask.id) else { throw DaymarkError("Missing task.") }
        let menu = try await host(BeforeTaskAction(task: fresh).frame(width: 185, height: 44), "task-menu")
        try await click(menu, x: 95, y: 21)
        try expect(local.page == .before && local.selection == fresh.id && local.location.section == .beforeNew,
                   "The task command opens the editor with exactly this task")
        let create = try await host(BeforeEditor(task: fresh), "new")
        try await type("Check the trim on a paper sample.", into: create)
        try record(create, "typed")
        try await click(create, x: 420, y: 25)
        try await Task.sleep(for: .milliseconds(270))
        try record(create, "new-preview")
        try await key(create, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(320))
        let created = try service.board()
        try expect(created.jobs.map(\.id) == [fresh.id] && created.topics.first?.rule.condition == .task(fresh.id) &&
                   created.topics.first?.text == "Check the trim on a paper sample." &&
                   db.all(MemoryPolicy.self).isEmpty && db.all(AgentRun.self).isEmpty,
                   "An authored check defaults to one task and needs no Memory or agent setup")
        close(create)
        try await key(menu, "z", code: 6, flags: .command)
        try await Task.sleep(for: .milliseconds(250))
        try expect(try service.board().topics.isEmpty, "Undo a newly created rule and preserve the task")
        close(menu)
        try db.delete(WorkItem.self, id: fresh.id)
        local.go(.dashboard)
        local.reload()
        let sample = try BeforeFixture.install(local, long: false)
        let board = try service.board()
        try expect(board.today.count == 3 && board.today.first?.id == sample.jacket.id,
                   "Today includes the deadline and puts the first planned job first")
        try expect(board.job(sample.similar.id) == nil && board.job(sample.anotherProject.id) == nil,
                   "A similar tag and a different project receive no checks")
        try expect(local.prefs.sizes(item) == [.glance, .standard, .wide, .tall, .large] &&
                   local.prefs.styles(item) == [.standard, .beforeWeek], "Both check widgets support five sizes")
        let days = board.week(from: local.now)
        guard let zero = days.firstIndex(where: { $0.jobs.isEmpty }) else { throw DaymarkError("Missing empty day.") }
        for style: DashboardStyle in [.standard, .beforeWeek] {
            let week = style == .beforeWeek
            for size in local.prefs.sizes(item) {
                let wide = size == .wide || size == .large
                let width: CGFloat = wide ? 530 : 234
                let name = (week ? "week-" : "today-") + size.rawValue
                local.go(.dashboard)
                let panel = try await host(WidgetBody(item: item, style: style, size: size).frame(width: width), name)
                let height = panel.frame.height
                try await click(panel, x: week && size != .glance ? 13 : 60,
                                y: height - (size == .glance ? 24 : week ? 90 : 14))
                try expect(local.page == .before && local.location.section == .beforeWeek &&
                           local.selectedDate == days[0].date && local.selection == nil, "Exact date for \(name)")
                if size != .glance {
                    if week {
                        let interval = (width + 3) / 7
                        try await click(panel, x: interval * (CGFloat(zero) + 0.5) - 1.5, y: height - 90)
                        try expect(local.selectedDate == days[zero].date, "Zero-count day opens from \(name)")
                    } else {
                        try await click(panel, x: 85, y: height - 67)
                        try expect(local.selection == sample.jacket.id, "Exact first task for \(name)")
                    }
                }
                if size == .tall || size == .large {
                    local.go(.dashboard)
                    try await click(panel, x: week ? 80 : 12, y: week ? 134 : 105)
                    try expect(week ? local.selection == sample.jacket.id : local.selectedDate == days[0].date,
                               "The lower companion has its own route on \(name)")
                }
                close(panel)
            }
        }

        local.go(.before)
        let list = try await host(BeforePage().frame(width: 520, height: 470), "list")
        try await click(list, x: 106, y: 262)
        try expect(local.selection == sample.jacket.id, "An aligned count row opens the exact task")
        try record(list, "task")
        close(list)

        guard let rule = board.topic(sample.local) else { throw DaymarkError("Missing personal rule.") }
        let editing = try await host(BeforeEditor(task: sample.jacket, topic: rule), "editor")
        try await key(editing, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(290))
        try record(editing, "confirmation")
        try expect(try db.get(BeforeRule.self, id: rule.id) == rule.rule, "Return previews without saving a check")
        var changed = sample.other
        changed.title += " later"
        try other.storeTask(changed)
        try await key(editing, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(250))
        try expect(try db.get(BeforeRule.self, id: rule.id) == rule.rule,
                   "The editor refuses to save over a changed match")
        try record(editing, "stale")
        close(editing)

        let another = try await host(BeforeEditor(task: sample.jacket, topic: rule), "editor-again")
        try await key(another, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(250))
        try await key(another, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(250))
        try expect(try db.get(BeforeRule.self, id: rule.id)?.revision != rule.rule.revision,
                   "Return previews and saves a current check")
        close(another)
        local.go(.before, id: sample.local, section: .beforeRules)
        guard let current = try service.board().topic(sample.local) else { throw DaymarkError("Missing current rule.") }
        let test = try await host(PageScroll { BeforeInspector(topic: current) }.frame(width: 520, height: 425), "test")
        try await type("#print", into: test)
        try record(test, "test-results")
        try await key(test, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(270))
        try record(test, "test-ready")
        try await click(test, x: 447, y: 125)
        try expect(local.page == .before && local.selection == sample.jacket.id &&
                   db.get(BeforeRule.self, id: sample.local) == current.rule,
                   "Testing an exact tag opens only the matching task without writing")
        close(test)
        local.go(.before, id: sample.local, section: .beforeRules)
        let reader = BeforeService(database: other)
        let grant = try await host(BeforeConfirmation(topic: current, action: .tools), "grant")
        try expect((try? reader.sharedCounts()) == nil, "Previewing tool access leaves sharing off")
        try await click(grant, x: 384, y: 25)
        try await Task.sleep(for: .milliseconds(210))
        let shared = try reader.sharedCounts()
        try expect(shared.rules == 1 && shared.openTasks == 3 && shared.checksDue == 3 && shared.tasksToday == 2,
                   "One explicit rule shares only its own pending totals")
        close(grant)
        guard let active = try service.board().topic(sample.local) else { throw DaymarkError("Missing shared rule.") }
        let revoke = try await host(BeforeConfirmation(topic: active, action: .tools), "revoke")
        try await click(revoke, x: 384, y: 25)
        try await Task.sleep(for: .milliseconds(210))
        try expect((try? reader.sharedCounts()) == nil, "Revocation applies immediately on a second connection")
        close(revoke)
        local.go(.before, id: sample.linked, section: .beforeRules)
        guard let source = try service.board().topic(sample.linked) else { throw DaymarkError("Missing linked rule.") }
        let selecting = try await host(BeforeEditor(task: sample.jacket, topic: source), "link")
        try await click(selecting, x: 122, y: 177)
        try await Task.sleep(for: .milliseconds(390))
        try record(selecting, "link-choices")
        try await click(selecting, x: 50, y: 205)
        try await key(selecting, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(340))
        try record(selecting, "link-preview")
        try await key(selecting, "\r", code: 36, flags: [])
        try await Task.sleep(for: .milliseconds(370))
        guard let verified = try service.board().topic(sample.linked) else { throw DaymarkError("Missing saved link.") }
        try expect(verified.rule.revision != source.rule.revision && verified.passage == source.passage &&
                   verified.matches.map(\.task.id) == [sample.jacket.id],
                   "A person can select a confirmed Memory passage and verify the exact task before saving")
        close(selecting)

        let request = AgentRequest(prompt: "Check this draft", taskID: sample.jacket.id)
        let plain = try AgentService(database: db).message(for: request)
        guard let job = try service.board(for: sample.jacket.id, moment: .agent).pending.first else {
            throw DaymarkError("Missing check before the request.")
        }
        let reminder = try await host(BeforeCueReader(taskID: job.id, moment: .agent), "private")
        try await click(reminder, x: 50, y: 186)
        try await Task.sleep(for: .milliseconds(230))
        try expect(try service.board(for: sample.jacket.id, moment: .agent).pending.isEmpty,
                   "The private reader records only the agent check")
        try expect(try AgentService(database: db).message(for: request) == plain &&
                   !plain.contains("printer’s quote") && db.all(AgentRun.self).isEmpty,
                   "Preparing a check never changes the outgoing bytes or contacts a model")
        try await key(reminder, "z", code: 6, flags: .command)
        try await Task.sleep(for: .milliseconds(280))
        try expect(try service.board(for: sample.jacket.id, moment: .agent).pending.count == 1,
                   "Command Z restores the independent agent check")
        close(reminder)

        local.go(.focus, id: sample.jacket.id)
        let focus = try await host(FocusPage().frame(width: 520, height: 430), "focus")
        try await click(focus, x: 340, y: 347)
        try await Task.sleep(for: .milliseconds(220))
        let first = try service.board(for: sample.jacket.id, moment: .focus)
        try expect(first.pending.first?.pending.count == 1 && local.currentSession == nil,
                   "Checking the first Focus prompt leaves one check and never starts work")
        try await key(focus, "z", code: 6, flags: .command)
        try await Task.sleep(for: .milliseconds(300))
        try expect(try service.board(for: sample.jacket.id, moment: .focus).pending.first?.pending.count == 2,
                   "Command Z restores the linked lesson")
        let reviewing = try await host(BeforeCueReader(taskID: sample.jacket.id, moment: .focus), "evidence")
        let policy = try MemoryPolicy.current(other).excluding(sample.source)
        try MemoryService(database: other).configure(policy)
        local.reload()
        try await Task.sleep(for: .milliseconds(420))
        try record(focus, "withdrawn")
        try record(reviewing, "evidence-withdrawn")
        close(reviewing)
        let remaining = try service.board(for: sample.jacket.id, moment: .focus)
        try expect(remaining.pending.first?.pending.map(\.rule.id) == [sample.local],
                   "A second connection withdraws the Memory cue and keeps the personal check")
        // The cue height changes after this second-connection refresh.
        for _ in 0..<3 {
            focus.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(140))
        }
        try await click(focus, x: 183, y: 64)
        for _ in 0..<15 where local.currentSession == nil {
            try await Task.sleep(for: .milliseconds(80))
        }
        try expect(local.currentSession?.taskID == sample.jacket.id,
                   "The narrow clock can still start in one click with a pending check")
        close(focus)
        local.prefs.disabled.insert(.tasks)
        try expect(local.prefs.styles(item) == [.standard] && !local.hasBefore(sample.jacket, moment: .agent),
                   "Tasks off removes the alternate view and the composer prompt")
        local.prefs.disabled.remove(.tasks)
        local.go(.before)
        try expect(local.page == .before && !local.prefs.widgets.contains(.before),
                   "A hidden widget leaves the checks page available")
        local.prefs.hiddenWidgets.remove(.before)
        try expect(local.prefs.widgets.contains(.before), "The widget can be enabled on an existing board")
        let originalRules = try db.all(BeforeRule.self)
        local.prefs.disabled.insert(.before)
        try expect(local.page == .dashboard && !local.enabled(.before) && !local.prefs.widgets.contains(.before) &&
                   !local.hasBefore(sample.jacket, moment: .focus) && (try? reader.board()) == nil,
                   "Turning off checks withdraws a visible widget, exits the module and blocks a second client")
        local.prefs.disabled.remove(.before)
        let restored = Workspace(database: other)
        try expect(restored.prefs.widgets.contains(.before) && restored.items(BeforeRule.self) == originalRules &&
                   restored.hasBefore(sample.jacket, moment: .focus),
                   "Enabling checks restores the same local rules and board after relaunch")
    }
}
#endif
