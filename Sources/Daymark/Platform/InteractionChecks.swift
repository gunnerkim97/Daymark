#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

/// Sends synthetic events exclusively to invisible Daymark fixture windows.
/// Disabled outside a debug preview. Never uses accessibility automation,
/// the system clipboard, network, calendar access, or real user records.
@MainActor
struct InteractionChecks {
    let window: WorkspaceWindow
    let model: Workspace

    func run() async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow,
              window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0,
              window.contentView?.bounds.size == NSSize(width: 1220, height: 1000),
              let pack = model.items(ExamplePack.self).first else { throw DaymarkError("Invalid interaction fixture") }
        if ProcessInfo.processInfo.environment["DAYMARK_INTERACTION_GROUP"] == "comparison" {
            try await answerComparisonChecks()
            try await proposalChecks()
            print("All comparison and proposal checks passed.")
            return
        }
        if ProcessInfo.processInfo.environment["DAYMARK_INTERACTION_GROUP"] == "tools" {
            try await menuAndToolChecks()
            print("All menu and tool interaction checks passed.")
            return
        }
        try expect(model.prefs.widgets == Preferences.firstBoard, "A fresh dashboard starts with eight everyday widgets")
        let everyday = model.prefs
        model.prefs = DashboardLayout.standard.applying(to: everyday)
        try await dashboard(pack)
        try await checkUndo(pack)
        try await capture()
        try await firstTaskChecks()
        try layouts()
        model.prefs = everyday
        try incoming(pack)
        try await roadmap(pack)
        try await lookup(pack)
        try await linkChecks()
        try await boardChecks(pack)
        try await widgetStyleChecks()
        try await workspaceMapChecks()
        try await canvasChecks()
        try await proofChecks()
        try await tableChecks()
        try await deskChecks()
        try await questionChecks()
        try await fileClaimChecks()
        try await listeningChecks()
        try await writingChecks()
        try await packChecks()
        try await diaryChecks()
        try await memoryChecks()
        try await watchChecks()
        try await beforeChecks()
        try await dispatchPlanChecks()
        try await briefReviewChecks()
        try await paperReturnChecks()
        try await decisionUpdateChecks()
        try await waitChecks()
        try await trialChecks()
        try await returnWindowChecks()
        try await daysTogetherChecks()
        try await memoryAtlasChecks()
        try await agentMemoryChecks()
        try await taskBoardChecks()
        try navigationCacheChecks()
        try await workspaceSearchChecks()
        try await searchActionChecks()
        try await projectPlanChecks()
        try await agentThreadChecks()
        try await reviewChecks()
        try await recurrenceChecks()
        try await rescheduleChecks()
        try await keyboardSafetyChecks()
        try await decisionChecks()
        try await reminderChecks()
        try await archiveChecks()
        try await backupChecks()
        try await mcpBuilderChecks()
        try await readingQueueChecks()
        try await playbookChecks()
        try await miniFocusChecks()
        try await fieldGuideChecks()
        try await forecastChecks()
        try await connectionHistoryChecks()
        try await referenceChecks()
        try await timeOptionsChecks()
        try await habitChecks()
        try await goalChecks()
        try await moduleBrowserChecks()
        try await menuAndToolChecks()
        print("All native interaction checks passed.")
    }

    // The Connections switch adds a row above results when Memory is on.
    func firstSearchResultY(in panel: NSWindow, model: Workspace) -> CGFloat {
        panel.frame.height - (model.enabled(.memory) ? 128 : 89)
    }

    private func menuAndToolChecks() async throws {
        try await agentMenuChecks()
        try await paperChecks()
        try await showChecks()
        try await peopleChecks()
        try await rehearsalChecks()
        try await privateDraftChecks()
        try await transformChecks()
        try await workshopChecks()
        try await handoffChecks()
        try await citationChecks()
        try await meetingPrepChecks()
        try await timeEstimateChecks()
        try await answerComparisonChecks()
        try await proposalChecks()
    }

    private func roadmap(_ pack: ExamplePack) async throws {
        guard let field = pack.projectIDs.first, let personal = pack.projectIDs.last,
              let p = model.item(Project.self, id: field), let mark = p.milestones?.first,
              let id = mark.taskID, let task = model.item(WorkItem.self, id: id) else {
            throw DaymarkError("No project fixture")
        }
        func pause() async throws { try await Task.sleep(for: .milliseconds(480)) }
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await pause()
            return panel
        }
        for width: CGFloat in [235,740,960] {
            let panel = try await host(ProjectsWidget().frame(width: width, height: 200))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 65, y: 167)
            try expect(model.page == .projects && model.selection == personal, "Open first project from widget width \(width)")
            model.go(.dashboard)
            try await pause()
        }
        model.go(.projects)
        try await pause()
        try await click(window, x: 304, y: 1000 - 252)
        try expect(model.page == .projects && model.selection == field, "Timeline project opens its overview")
        try await pause()
        try await click(window, x: 286, y: 1000 - 98)
        try expect(model.page == .projects && model.selection == nil, "Return to projects")
        try await pause()
        try await click(window, x: 1160, y: 1000 - 559)
        try expect(model.item(Project.self, id: field)?.milestones?.first?.isDone == true, "Complete milestone by click")
        try expect(model.item(WorkItem.self, id: id) == task, "No implicit task completion")
        let service = RoadmapService(database: model.db)
        guard let changed = model.item(Project.self, id: field), let done = changed.milestones?.first else { throw DaymarkError("Lost milestone") }
        let reopened = try service.setCompleted(done, in: changed, done: false)
        model.reload()
        let row = RoadmapIndex(projects: [reopened], tasks: model.tasks).projects[0]
        let destination = Planner().addingDays(5, to: model.now)
        let draft = RoadmapDraft(row, original: mark, day: destination)
        if let next = row.unscheduled.first {
            let plan = try RoadmapPlan(next, on: destination, in: row)
            let panel = try await host(RoadmapPlanReview(plan: plan, back: {}, close: {}).padding(16).frame(width: 350))
            defer { panel.orderOut(nil) }
            try await key(panel, "\r", code: 36, flags: [])
            try expect(model.item(WorkItem.self, id: next.id)?.day == destination, "Schedule from project day")
            try await key(window, "z", code: 6, flags: .command)
            try expect(model.item(WorkItem.self, id: next.id) == next, "Undo appointment with Command-Z")
        }
        var saved: RoadmapMilestone?
        for apply in [false, true] {
            let panel = try await host(RoadmapMilestoneEditor(draft) { saved = $0 })
            defer { panel.orderOut(nil) }
            if apply {
                try await key(panel, "\r", code: 36, flags: [])
                try expect(saved?.day == destination, "Return applies milestone review")
                let restart = try Database(url: model.db.url)
                try expect(try restart.get(Project.self, id: field)?.milestones?.first?.day == destination, "Milestone survives reconnect")
                try expect(try restart.get(WorkItem.self, id: id) == task, "No change to the linked task")
            } else {
                try await key(panel, "\u{1b}", code: 53, flags: [])
                try expect(saved == nil && model.item(Project.self, id: field)?.milestones?.first == mark, "Esc leaves the project untouched")
            }
        }
    }

    func expect(_ ok: Bool, _ name: String) throws {
        guard ok else { throw DaymarkError("Interaction check failed for " + name) }
        print("Passed " + name)
        fflush(stdout)
    }

    func click(_ target: NSWindow, x: CGFloat, y: CGFloat) async throws {
        guard target is SnapshotWindow, target.frame.maxX < 0, target.frame.maxY < 0, target.alphaValue == 0 else {
            throw DaymarkError("Expected an invisible test window")
        }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            guard let result = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                throw DaymarkError("Unable to create test click")
            }
            return result
        }
        NSApp.postEvent(try event(.leftMouseUp), atStart: true)
        target.sendEvent(try event(.leftMouseDown))
        try await Task.sleep(for: .milliseconds(240))
    }

    func key(_ target: NSWindow, _ text: String, code: UInt16, flags: NSEvent.ModifierFlags) async throws {
        guard target is SnapshotWindow, target.alphaValue == 0, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: target.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code) else { throw DaymarkError("Expected an invisible test window") }
        _ = target.performKeyEquivalent(with: event)
        try await Task.sleep(for: .milliseconds(290))
    }

    /// Read the in-process native accessibility tree. Never request permission
    /// to inspect other apps or use a system-wide accessibility bridge.
    func renderedLabels(_ window: NSWindow) -> [String] {
        var seen = Set<ObjectIdentifier>()
        var labels = [String]()
        func walk(_ object: Any, depth: Int) {
            guard depth < 24, seen.insert(ObjectIdentifier(object as AnyObject)).inserted else { return }
            let element = object as? NSAccessibilityProtocol
            if let element {
                labels += [element.accessibilityTitle(), element.accessibilityLabel(), element.accessibilityHelp(),
                           element.accessibilityValue() as? String, (element.accessibilityValue() as? NSAttributedString)?.string].compactMap { $0 }
                for child in element.accessibilityChildren() ?? [] { walk(child, depth: depth + 1) }
            }
            if let view = object as? NSView {
                for child in view.subviews { walk(child, depth: depth + 1) }
            }
        }
        if let content = window.contentView { walk(content, depth: 0) }
        return labels
    }

    private func dashboard(_ pack: ExamplePack) async throws {
        let question = model.items(ResearchQuestion.self).first?.id
        let blocked = model.items(AgentRun.self).first { $0.status == .blocked }?.id
        let routine = model.items(Routine.self).sorted(by: Routine.scheduledOrder).first?.id
        let today = model.now
        let past = Planner().addingDays(-5, to: today)
        func isDay(_ date: Date) -> Bool {
            Calendar.current.isDate(model.selectedDate ?? .distantPast, inSameDayAs: date)
        }
        let previousGroups = model.prefs.foldedSidebarGroups
        model.prefs.folded = []
        defer { model.prefs.foldedSidebarGroups = previousGroups }
        let route = ModuleRoute(model.prefs)
        var row = route.primary.count
        var vertical = [ModuleID: CGFloat]()
        for section in route.sections {
            row += 1
            for item in section.items {
                vertical[item] = 116 + 38 * CGFloat(row)
                row += 1
            }
        }
        let projectY = CGFloat(158 + 38 * row)
        let testHeight = max(1000, projectY + 110)
        if testHeight > 1000 { window.setContentSize(NSSize(width: 1220, height: testHeight)) }
        defer { if testHeight > 1000 { window.setContentSize(NSSize(width: 1220, height: 1000)) } }
        func linkY(_ page: ModuleID) -> CGFloat {
            vertical[page] ?? -100
        }
        let tests: [(String, CGFloat, CGFloat, () -> Bool)] = [
            ("Today heading",300,125,{ model.page == .tasks && isDay(today) }),
            ("Today overflow",825,346,{ model.page == .tasks && isDay(today) }),
            ("Schedule heading",959,125,{ model.page == .planner && isDay(today) }),
            ("Schedule rail",1017,195,{ model.page == .planner && isDay(today) }),
            ("Focus heading",304,414,{ model.page == .focus }),
            ("Review heading",650,414,{ model.page == .review }),
            ("Review day",633,550,{ model.page == .review && isDay(past) }),
            ("Library note",1005,450,{ model.page == .library && pack.notes.contains(model.selection ?? UUID()) }),
            ("Research row",363,746,{ model.page == .research && question != nil && model.selection == question }),
            ("Agent needing review",707,810,{ model.page == .agents && blocked != nil && model.selection == blocked }),
            ("Active agents",619,733,{ model.page == .agents && model.location.section == .activeAgents }),
            ("Blocked agents",816,733,{ model.page == .agents && model.location.section == .waitingAgents }),
            ("Current routine",1000,765,{ model.page == .routines && routine != nil && model.selection == routine }),
            ("Active schedules",935,734,{ model.page == .routines && model.location.section == .enabledSchedules }),
            ("Workspace map heading",963,983,{ model.page == .workspaceMap }),
            ("Briefing heading",631,983,{ model.page == .briefing }),
            ("Briefing sidebar",65,306,{ model.page == .briefing }),
            ("Forecast sidebar",65,344,{ model.page == .forecast }),
            ("Habits sidebar",65,382,{ model.page == .habits }),
            ("Goals sidebar",65,420,{ model.page == .goals }),
            ("Workspace map sidebar",65,linkY(.workspaceMap),{ model.page == .workspaceMap }),
            ("Canvas sidebar",65,linkY(.canvas),{ model.page == .canvas }),
            ("Private drafts sidebar",65,linkY(.drafts),{ model.page == .drafts }),
            ("Rehearsal sidebar",65,linkY(.rehearsal),{ model.page == .rehearsal }),
            ("Table Lab sidebar",65,linkY(.tables),{ model.page == .tables }),
            ("Questions sidebar",65,linkY(.questions),{ model.page == .questions }),
            ("Desks sidebar",65,linkY(.desks),{ model.page == .desks }),
            ("Reading packs sidebar",65,linkY(.packs),{ model.page == .packs }),
            ("Diary sidebar",65,linkY(.diary),{ model.page == .diary }),
            ("Listening sidebar",65,linkY(.listening),{ model.page == .listening }),
            ("Writing room sidebar",65,linkY(.writing),{ model.page == .writing }),
            ("Transforms sidebar",65,linkY(.transforms),{ model.page == .transforms }),
            ("Proofs sidebar",65,linkY(.proofs),{ model.page == .proofs }),
            ("Run of show sidebar",65,linkY(.show),{ model.page == .show }),
            ("People sidebar",65,linkY(.people),{ model.page == .people }),
            ("Proposals sidebar",65,linkY(.proposals),{ model.page == .proposals }),
            ("Project sidebar",65,projectY,{ model.page == .tasks && model.selection == pack.projectIDs.first })
        ]
        for (name, x, y, valid) in tests {
            model.go(.dashboard)
            try await Task.sleep(for: .milliseconds(390))
            try await click(window, x: x, y: testHeight - y)
            try expect(valid(), name)
        }
        model.go(.dashboard)
    }

    private func checkUndo(_ pack: ExamplePack) async throws {
        guard let id = pack.tasks.dropFirst().first, let task = model.item(WorkItem.self, id: id) else {
            throw DaymarkError("No task fixture")
        }
        model.toggle(task)
        try expect(model.item(WorkItem.self, id: id)?.isDone == true, "Complete task")
        try await key(window, "z", code: 6, flags: .command)
        try expect(model.item(WorkItem.self, id: id) == task, "Undo task with Command-Z")
    }

    private func editor(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        for child in view.subviews { if let match = editor(in: child) { return match } }
        return nil
    }

    private func lookup(_ pack: ExamplePack) async throws {
        guard let id = pack.tasks.dropFirst().first, let note = pack.notes.last else { throw DaymarkError("Missing search records") }
        for quick in [true, false] {
            model.modal = nil
            model.go(.dashboard)
            let host = NSHostingView(rootView: CommandPalette().environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            defer { panel.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(420))
            guard let input = editor(in: host) else { throw DaymarkError("No workspace search field") }
            let term = quick ? "Field journal outline" : "Edit the riverside interview"
            input.insertText(term, replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(quick ? 12 : 410))
            input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            try await Task.sleep(for: .milliseconds(510))
            if quick {
                try expect(model.page == .library && model.selection == note, "Quick Return uses the current note query")
            } else {
                guard case .task(let task, let isNew, _) = model.modal else { throw DaymarkError("No search task result") }
                try expect(task.id == id && !isNew, "Return opens an existing task from search")
            }
            model.modal = nil
        }
    }

    private func linkChecks() async throws {
        guard let first = model.tasks.first(where: { $0.title == "Edit the riverside interview" }),
              let next = model.tasks.first(where: { $0.id != first.id }) else {
            throw DaymarkError("Missing task link fixtures")
        }
        var chosen: UUID?
        let host = NSHostingView(rootView: TaskLinkPicker(item: next) { chosen = $0 }
            .environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(520))
        guard let input = editor(in: host) else { throw DaymarkError("No prerequisite search field") }
        input.insertText(first.title, replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(12))
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(440))
        try expect(chosen == first.id, "Prerequisite picker uses the latest search on quick Return")
        try expect(model.dependencies.items[next.id] == next, "Picking a prerequisite leaves the saved task alone")
    }

    private func capture() async throws {
        let example = "검토 Review the proof tomorrow 09:45 45m #print #writing +Studio !!"
        for action in ["Command-Return", "Details click", "Return"] {
            var captured: WorkItem?
            var closed = false
            let host = NSHostingView(rootView: QuickCapture(onClose: { closed = true }, onDetails: { task, _ in
                captured = task
            }).environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            defer { panel.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(380))
            guard let input = editor(in: host) else { throw DaymarkError("No editing field") }
            input.insertText(example, replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(380))
            panel.setContentSize(host.fittingSize)
            try await Task.sleep(for: .milliseconds(210))
            if action == "Details click" { try await click(panel, x: 135, y: 35) }
            else { try await key(panel, "\r", code: 36, flags: action == "Return" ? [] : .command) }
            let matches = model.tasks.filter { $0.title == "검토 Review the proof" }
            if action == "Return" {
                try expect(closed && matches.count == 1, "Return creates exactly one task")
                captured = matches.first
            } else { try expect(!closed && matches.isEmpty, "Details stays a draft") }
            guard let task = captured else { throw DaymarkError("Missing capture from " + action) }
            let day = Planner().addingDays(1, to: model.now)
            try expect(task.title == "검토 Review the proof" && task.duration == 45 && task.minute == 585 &&
                       task.priority == 2 && task.tags == ["print", "writing"] && task.day == day &&
                       task.projectID == model.projects.first(where: { $0.name == "Studio" })?.id, action + " details")
        }
    }

    private func incoming(_ pack: ExamplePack) throws {
        guard let note = pack.notes.first, let task = pack.tasks.first, let question = pack.questionID,
              let project = pack.projectIDs.first, let routine = model.items(Routine.self).first,
              let run = model.items(AgentRun.self).first else { throw DaymarkError("Missing link fixtures") }
        model.modal = nil
        let links: [(DaymarkLink.Kind, UUID, ModuleID)] = [
            (.note, note, .library), (.question, question, .research), (.routine, routine.id, .routines),
            (.run, run.id, .agents), (.project, project, .projects)
        ]
        for (kind, id, page) in links {
            try model.open(.record(kind, id))
            try expect(model.page == page && model.selection == id, "Open link to " + kind.rawValue)
        }
        let snapshot = model.tasks
        try model.open(.record(.task, task))
        if case .task(let item, let isNew, _) = model.modal {
            try expect(!isNew && item.id == task, "Open task link in editor")
        } else { throw DaymarkError("Task link did not open an editor") }
        do {
            try model.open(.capture("Should not replace editor"))
            throw DaymarkError("Link replaced an active sheet")
        } catch {
            try expect(model.modal?.id == "task-\(task)", "Keep the existing editor")
        }
        model.modal = nil
        model.prefs.disabled.insert(.library)
        let before = model.location
        var refused = false
        do { try model.open(.record(.note, note)) } catch { refused = true }
        try expect(refused && model.location == before, "Do not route a link into a disabled module")
        model.prefs.disabled.remove(.library)
        let service = SelectionServices()
        service.model = model
        service.prepare = { true }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let selection = "텍스트 메모\nTwo lines of a note"
        board.setString(selection, forType: .string)
        var problem: NSString?
        service.captureSelection(board, userData: "note", error: &problem)
        guard case .selectedNote(let draft) = model.modal else { throw DaymarkError("Cannot preview a selection") }
        try expect(problem == nil && draft.body == selection && model.item(Note.self, id: draft.id) == nil,
                   "Preview a note without saving it")
        model.modal = nil
        service.captureSelection(board, userData: "task", error: &problem)
        guard case .batch(let group, let text) = model.modal else { throw DaymarkError("Cannot preview a list") }
        try expect(problem == nil && text == selection && group == project && snapshot == model.tasks,
                   "Preview selected lines in the active project")
        model.modal = nil
        try model.open(.capture("Single task tomorrow #reading"))
        try expect(model.modal?.id == "selection" && snapshot == model.tasks, "Preview a capture link without a write")
        model.modal = nil
        model.go(.dashboard)
    }

    private func boardChecks(_ pack: ExamplePack) async throws {
        guard let project = pack.projectIDs.first, let note = pack.notes.first, let task = pack.tasks.first,
              let question = model.items(ResearchQuestion.self).first?.id else { throw DaymarkError("Missing pin fixtures") }
        let baseline = model.prefs
        let view = BoardItem(.tasks, TaskViewRule.starters[0].id)
        let pins = [view, BoardItem(.projects, project), BoardItem(.library, note), BoardItem(.research, question), BoardItem(taskID: task)]
        var layout = baseline
        for pin in pins.reversed() { layout.pin(pin) }
        layout.pin(view)
        try expect(layout.visibleBoard.prefix(pins.count).elementsEqual(pins) && layout.pins?.count == pins.count, "Pin sources once in order")
        layout.widthToggle(view)
        layout.reposition(pins[2], at: BoardItem(.planner))
        let saved = DashboardLayout(name: "Today’s references", from: layout)
        try model.db.save(saved)
        let reopened = try model.db.get(DashboardLayout.self, id: saved.id)
        try expect(reopened?.applying(to: baseline) == layout, "Pinned widths and positions survive reopening")
        layout.disabled.insert(.projects)
        try expect(!layout.visibleBoard.contains(pins[1]) && layout.board.contains(pins[1]), "Module switch preserves a hidden pin")
        layout.disabled.remove(.projects)
        model.prefs = layout
        model.adjustPin(view, add: false)
        try expect(!model.prefs.board.contains(view), "Remove only the dashboard pin")
        model.undoNotice()
        try expect(model.prefs == layout, "Restore a pin with its original width and position")
        for item in pins {
            model.go(.dashboard)
            let host = NSHostingView(rootView: WidgetCard(module: item).frame(width: 302, height: 270)
                .environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            defer { panel.orderOut(nil) }
            // Let the main window finish changing pages and lay out the
            // isolated card before sending its single synthetic click.
            try await Task.sleep(for: .milliseconds(620))
            host.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            try await click(panel, x: 65, y: 242)
            if model.page != item.module || model.selection != item.target {
                print("Expected \(item.module) and target, got \(model.page), size \(host.bounds.size), matched target \(model.selection == item.target)")
            }
            if item.singleTask { try expect(model.location.section == .taskMap, "Task pin opens its dependency map") }
            try expect(model.page == item.module && model.selection == item.target, "Open pinned \(item.noun.lowercased()) from dashboard")
        }
        model.go(.dashboard)
        model.prefs = baseline
    }

    private func layouts() throws {
        let baseline = model.prefs
        var draft = baseline
        draft.disabled.insert(.agents)
        draft.order.swapAt(0, 1)
        draft.hiddenWidgets.insert(.planner)
        var earlier = DashboardLayout(name: "Saved before new modules", from: draft)
        earlier.order = [.tasks, .planner, .focus, .review, .library, .research]
        earlier.hidden = [.planner, .review, .library, .research]
        let restored = earlier.applying(to: baseline)
        try expect(restored.widgets == [.tasks, .focus] && restored.order.count == ModuleID.features.count,
                   "Old layouts preserve visible items while including every other module in Choose widgets")
        let snapshot = DashboardLayout(name: "Test", from: draft)
        try model.db.save(snapshot)
        guard let decoded = try model.db.get(DashboardLayout.self, id: snapshot.id) else {
            throw DaymarkError("Missing layout")
        }
        let applied = decoded.applying(to: baseline)
        try expect(applied.widgets == draft.order.filter { $0 != .planner } && applied.disabled == baseline.disabled,
                   "Restoring widgets preserves module settings")
        model.chooseDashboard(decoded)
        try expect(model.prefs == applied, "Apply named layout")
        model.undoNotice()
        try expect(model.prefs == baseline, "Undo layout")
    }
}
#endif
