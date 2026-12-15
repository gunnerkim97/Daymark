import AppKit
import SwiftUI
import Combine
import UserNotifications
import DaymarkCore

/// Respect live text editing before acting on the workspace's current Undo offer.
/// AppKit can otherwise handle the key in an empty window undo manager.
class WorkspaceWindow: NSWindow {
    weak var workspace: Workspace?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if event.type == .keyDown, event.isARepeat, workspace?.page == .show, attachedSheet == nil,
           (flags == .command && event.keyCode == 36 ||
            flags == [.command, .shift] && event.charactersIgnoringModifiers?.lowercased() == "p") {
            return true
        }
        if event.type == .keyDown, flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z",
           attachedSheet == nil, let workspace, workspace.modal == nil, workspace.notice?.undo != nil {
            if let editor = firstResponder as? NSTextView, editor.hasMarkedText() || editor.undoManager?.canUndo == true {
                return super.performKeyEquivalent(with: event)
            }
            workspace.undoNotice()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Keep render-only windows outside every display, including screens with a
/// negative origin. Captures use the backing store and never need focus.
final class SnapshotWindow: WorkspaceWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class DaymarkDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate, NSMenuItemValidation {
    private var window: WorkspaceWindow!
    private var model: Workspace!
    private var observation: AnyCancellable?
    private var heartbeat: Timer?
    private let capture = CaptureController()
    private let quickSearch = QuickSearchController()
    private let todayMenu = TodayMenu()
    private let showPanel = ShowPanelController()
    private let miniFocus = MiniFocusController()
    private let selectionServices = SelectionServices()
    private var launchURL: URL?
    private var lastRoutineMinute = -1
    private let env = ProcessInfo.processInfo.environment
    private var preview: Bool { env["DAYMARK_PREVIEW"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let db: Database
            if preview {
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                db = try Database(url: dir.appendingPathComponent("Preview.sqlite"))
                if env["DAYMARK_EMPTY"] != "1" {
                    try ExamplePack.add(to: db, full: true)
                    #if DEBUG
                    if env["DAYMARK_LONG"] == "1" { try RenderFixtures.longText(in: db) }
                    if env["DAYMARK_RUNS"] == "1" { try RenderFixtures.agentActivity(in: db) }
                    #endif
                    try RoutineService(database: db).save(Routine(title: "Morning plan", action: .dayPlan, schedule: .weekdays(minute: 510)))
                    try RoutineService(database: db).save(Routine(title: "Evening review", action: .wrapUp, schedule: .daily(minute: 1080)))
                }
            } else { db = try Database() }
            model = Workspace(database: db)
            if !preview { try AgentService(database: db).recoverInterrupted() }
        } catch {
            if preview { fputs("Preview failed: \(error)\n", stderr); exit(1) }
            let alert = NSAlert(error: error)
            alert.messageText = "Daymark couldn’t open your workspace"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0,y: 0,width: 1440,height: 900)
        let width = min(1230, screen.width - 56)
        let height = min(850, screen.height - 56)
        let rect = NSRect(x: 0, y: 0, width: width, height: height)
        let mask: NSWindow.StyleMask = [.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView]
        if preview {
            window = SnapshotWindow(contentRect: rect, styleMask: mask, backing: .buffered, defer: false)
            window.alphaValue = 0
        } else {
            window = WorkspaceWindow(contentRect: rect, styleMask: mask, backing: .buffered, defer: false)
        }
        window.workspace = model
        window.title = "Daymark"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 610, height: 555)
        window.delegate = self
        window.center()
        if !preview { window.setFrameAutosaveName("Daymark.Workspace") }
        let host = NSHostingView(rootView: Shell().environmentObject(model))
        host.sizingOptions = []
        window.contentView = host
        observation = model.$prefs.map(\.appearance).removeDuplicates().sink { [weak self] mode in
            let style: NSAppearance? = mode == .system ? nil : NSAppearance(named: mode == .light ? .aqua : .darkAqua)
            self?.window.appearance = style
            NSApp.appearance = style
        }
        if preview {
            Task { await runPreviews() }
            return
        }
        DeviceSync.shared.attach(model.db)
        buildMenu()
        if Bundle.main.bundleIdentifier == "app.daymark.workspace" {
            selectionServices.model = model
            selectionServices.prepare = { [weak self] in self?.ready == true }
            NSApp.servicesProvider = selectionServices
        }
        CaptureShortcut.search.show = { [weak self] in self?.search() }
        CaptureShortcut.shared.show = { [weak self] in
            guard let self else { return }
            guard self.window.attachedSheet == nil, self.model.enabled(.tasks) else { self.show(); return }
            self.quickSearch.close()
            self.capture.present(model: self.model) { item, name in
                self.show()
                self.model.modal = .task(item, isNew: true, projectName: name)
            }
        }
        model.presentShowPanel = { [weak self] in
            guard let self else { return }
            self.showPanel.present(self.model) { [weak self] in
                guard let self, self.ready, self.model.modal == nil, self.model.enabled(.show),
                      let live = self.model.liveShow else { return }
                self.model.go(.show, id: live.orderID, section: .showCue(live.current.id))
            }
        }
        model.showMiniFocus = { [weak self] id in
            guard let self else { return }
            self.miniFocus.present(self.model, task: id) { [weak self] target in
                guard let self, self.ready, self.model.modal == nil, self.model.enabled(.focus) else { return }
                self.model.go(.focus, id: target)
            }
        }
        todayMenu.perform = { [weak self] action in
            guard let self else { return }
            if case .miniFocus = action { self.showMiniFocus(); return }
            if case .search = action { self.search(); return }
            if case .capture = action { CaptureShortcut.shared.show?(); return }
            guard self.ready, self.model.modal == nil else { return }
            switch action {
            case .show(let page): self.model.go(page, date: page == .planner ? self.model.now : nil)
            case .edit(let task):
                if let current = self.model.item(WorkItem.self, id: task.id) { self.model.editTask(current) }
                else { self.model.toast("This task is no longer available") }
            case .day: self.model.go(.tasks, date: self.model.now)
            case .inbox: self.model.go(.tasks, section: .inbox)
            case .preferences: self.model.go(.settings, section: .thisMac)
            case .run(let id): self.model.openMenuAgent(id)
            case .status(let id):
                if self.model.enabled(.agents) {
                    self.model.go(.agents, id: self.model.enabled(.tasks) ? id : nil, section: .workerStatus)
                }
            case .capture, .miniFocus, .search: break
            }
        }
        CaptureShortcut.shared.activate()
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
        show()
        if let url = launchURL {
            launchURL = nil
            application(NSApp, open: [url])
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !preview, let url = urls.first else { return }
        guard window != nil, model != nil else { launchURL = url; return }
        guard ready, model.modal == nil else { model.toast("Finish the open sheet before opening a link"); return }
        model.tick()
        do { try model.open(DaymarkLink(url: url)) }
        catch { model.report(error) }
    }

    private func tick() {
        model.tick()
        model.checkFocus()
        todayMenu.update(model)
        showPanel.closeIfNeeded(model)
        miniFocus.closeIfNeeded(model)
        let minute = Int(Date().timeIntervalSince1970 / 60)
        if minute != lastRoutineMinute && model.enabled(.routines) {
            lastRoutineMinute = minute
            let runner = RoutineService(database: model.db, agentsEnabled: model.enabled(.agents))
            Task.detached(priority: .utility) { await runner.tick() }
        }
    }

    @discardableResult
    func buildMenu(install: Bool = true) -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let parent = NSMenuItem()
            let child = NSMenu(title: title)
            parent.submenu = child
            bar.addItem(parent)
            return child
        }
        func add(_ menu: NSMenu, _ title: String, _ key: String, _ selector: Selector, _ mods: NSEvent.ModifierFlags = .command, responder: Bool = false) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
            if !responder { item.target = self }
            item.keyEquivalentModifierMask = mods
            return item
        }
        let app = menu("Daymark")
        _ = add(app, "About Daymark", "", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), responder: true)
        _ = add(app, "Settings…", ",", #selector(settings))
        app.addItem(.separator())
        _ = add(app, "Hide Daymark", "h", #selector(NSApplication.hide(_:)), responder: true)
        _ = add(app, "Hide Others", "h", #selector(NSApplication.hideOtherApplications(_:)), [.option,.command], responder: true)
        _ = add(app, "Show All", "", #selector(NSApplication.unhideAllApplications(_:)), responder: true)
        app.addItem(.separator())
        _ = add(app, "Quit Daymark", "q", #selector(NSApplication.terminate(_:)), responder: true)
        let file = menu("File")
        _ = add(file, "New Task…", "n", #selector(newTask))
        _ = add(file, "Copy from Reminders…", "", #selector(copyReminders))
        _ = add(file, "Add a List of Tasks…", "l", #selector(addList), [.command,.shift])
        _ = add(file, "New Meeting Note…", "m", #selector(meeting), [.command,.shift])
        _ = add(file, "New Project…", "n", #selector(project), [.command,.shift])
        _ = add(file, "Triage Tasks…", "i", #selector(triage), [.command,.shift])
        _ = add(file, "Task Templates…", "t", #selector(templates), [.command,.shift])
        _ = add(file, "What Fits?", "f", #selector(taskFit), [.command,.shift])
        _ = add(file, "Recall Passages…", "r", #selector(recall), [.command,.shift])
        _ = add(file, "Search…", "k", #selector(search))
        file.addItem(.separator())
        _ = add(file, "Close Window", "w", #selector(NSWindow.performClose(_:)), responder: true)
        let edit = menu("Edit")
        _ = add(edit, "Undo", "z", #selector(undo(_:)), responder: true)
        _ = add(edit, "Redo", "z", Selector(("redo:")), [.command,.shift], responder: true)
        edit.addItem(.separator())
        _ = add(edit, "Cut", "x", #selector(NSText.cut(_:)), responder: true)
        _ = add(edit, "Copy", "c", #selector(NSText.copy(_:)), responder: true)
        _ = add(edit, "Paste", "v", #selector(NSText.paste(_:)), responder: true)
        _ = add(edit, "Select All", "a", #selector(NSText.selectAll(_:)), responder: true)
        let view = menu("View")
        _ = add(view, "Browse Modules…", "u", #selector(browseModules), [.shift,.command])
        _ = add(view, "Back", "[", #selector(back))
        _ = add(view, "Toggle Sidebar", "s", #selector(sidebar), [.command,.control])
        view.addItem(.separator())
        for (index, m) in ModuleID.allCases.dropLast().enumerated() {
            let item = add(view, m.title, index < 9 ? String(index + 1) : "", #selector(navigate(_:)))
            item.representedObject = m.rawValue
        }
        view.addItem(.separator())
        _ = add(view, "Enter Full Screen", "f", #selector(NSWindow.toggleFullScreen(_:)), [.control,.command], responder: true)
        let win = menu("Window")
        _ = add(win, "Minimize", "m", #selector(NSWindow.performMiniaturize(_:)), responder: true)
        _ = add(win, "Zoom", "", #selector(NSWindow.performZoom(_:)), responder: true)
        _ = add(win, "Daymark", "0", #selector(show))
        _ = add(win, "Mini Focus", "0", #selector(showMiniFocus), [.command, .shift])
        if install { NSApp.windowsMenu = win }
        let help = menu("Help")
        _ = add(help, "Daymark Guide", "/", #selector(guide), [.shift, .command])
        _ = add(help, "Keyboard Shortcuts", "/", #selector(shortcuts))
        if install { NSApp.mainMenu = bar }
        return bar
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let model, let window else { return false }
        switch item.action {
        case #selector(show): return true
        case #selector(showMiniFocus): return model.enabled(.focus) && window.attachedSheet == nil
        case #selector(undo(_:)): return model.notice?.undo != nil && window.attachedSheet == nil
        case #selector(project): return (model.enabled(.tasks) || model.enabled(.projects)) && window.attachedSheet == nil
        case #selector(taskFit): return model.canSuggestTasks && window.attachedSheet == nil
        case #selector(recall), #selector(meeting): return model.enabled(.library) && window.attachedSheet == nil
        case #selector(copyReminders), #selector(newTask), #selector(addList), #selector(triage), #selector(templates): return model.enabled(.tasks) && window.attachedSheet == nil
        case #selector(navigate(_:)):
            guard let name = item.representedObject as? String, let m = ModuleID(rawValue: name) else { return false }
            return model.enabled(m) && window.attachedSheet == nil
        case #selector(sidebar):
            let automatic = model.prefs.layout == .automatic
            return window.frame.width >= (automatic ? 880 : 735) && model.prefs.layout != .horizontal && window.attachedSheet == nil
        case #selector(back): return !model.history.isEmpty && window.attachedSheet == nil
        default: return window.attachedSheet == nil
        }
    }

    @objc func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func meeting() { if ready && model.enabled(.library) { model.modal = .meeting(MeetingDraft()) } }
    @objc func taskFit() { if ready { model.showFit() } }
    @objc func recall() { if ready && model.enabled(.library) { model.modal = .recall("", project: model.enabled(.projects) ? model.activeProjectID : nil) } }
    @objc func newTask() { if ready && model.enabled(.tasks) { model.modal = .capture } }
    @objc func copyReminders() {
        if ready && model.enabled(.tasks) {
            model.modal = .copyReminders(model.enabled(.projects) ? model.activeProjectID : nil)
        }
    }
    @objc func addList() { if ready && model.enabled(.tasks) { model.modal = .batch(model.activeProjectID, "") } }
    @objc func triage() { if ready && model.enabled(.tasks) { model.modal = .triage(model.activeProjectID) } }
    @objc func templates() { if ready && model.enabled(.tasks) { model.modal = .templates([], model.activeProjectID) } }
    @objc func project() { if ready && (model.enabled(.tasks) || model.enabled(.projects)) { model.modal = .project(Project(name: "")) } }
    @objc func settings() { if ready { model.go(.settings) } }
    @objc func search() {
        guard !preview else { model.modal = .search; return }
        guard !capture.isVisible else { return }
        guard window.attachedSheet == nil, model.modal == nil else { show(); return }
        model.tick()
        quickSearch.toggle(model: model) { [weak self] in
            guard let self, self.window.attachedSheet == nil, self.model.modal == nil else { return false }
            self.show()
            return true
        }
    }
    @objc func browseModules() { if ready { model.modal = .moduleBrowser } }
    @objc func guide() { if ready { model.modal = .guide } }
    @objc func shortcuts() { if ready { model.modal = .shortcuts } }
    @objc func sidebar() { if ready { model.sidebarCollapsed.toggle() } }
    @objc func back() { if ready { model.back() } }
    @objc func showMiniFocus() {
        guard model.enabled(.focus), window.attachedSheet == nil else { return }
        model.showMiniFocus?(model.currentSession?.taskID)
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        showPanel.refreshPosition()
        miniFocus.refreshPosition()
    }
    @objc func showFocus() { if ready { model.go(.focus) } }
    @objc func undo(_ sender: Any?) { model.undoNotice() }
    @objc func navigate(_ item: NSMenuItem) {
        if ready, let name = item.representedObject as? String, let module = ModuleID(rawValue: name) { model.go(module) }
    }
    var ready: Bool {
        show()
        return window.attachedSheet == nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === window {
            model?.privateDraft.clear()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, !preview else { return .terminateNow }
        return model.writingRoom.canQuit() ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let raw = notification.request.content.userInfo["taskID"] as? String
        Task { @MainActor in
            guard let model else { completionHandler([]); return }
            model.tick()
            completionHandler(model.alertDestination(taskID: raw) != nil ? [.banner, .sound] : [])
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["taskID"] as? String
        Task { @MainActor in
            if let model {
                model.tick()
                model.openAlert(taskID: raw) { self.ready }
            }
            completionHandler()
        }
    }

    private func runPreviews() async {
        guard let folder = env["DAYMARK_PREVIEW"], let content = window.contentView else { exit(2) }
        let out = URL(fileURLWithPath: folder)
        let pageNames = env["DAYMARK_PAGES"]?.split(separator: ",").map(String.init) ?? ModuleID.allCases.map(\.rawValue)
        let width = Double(env["DAYMARK_WIDTH"] ?? "") ?? 1220
        let height = Double(env["DAYMARK_HEIGHT"] ?? "") ?? 832
        model.prefs.appearance = env["DAYMARK_DARK"] == "1" ? .dark : .light
        model.prefs.layout = NavigationLayout(rawValue: env["DAYMARK_LAYOUT"] ?? "") ?? .automatic
        window.setContentSize(NSSize(width: width, height: height))
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderBack(nil)
        do {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            #if DEBUG
            if env["DAYMARK_EXAMPLE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryExampleChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory example checks passed.")
                exit(0)
            }
            if env["DAYMARK_GUIDE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).fieldGuideChecks()
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Guide checks passed.")
                exit(0)
            }
            if env["DAYMARK_PRACTICE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryPracticeChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory practice checks passed.")
                exit(0)
            }
            if env["DAYMARK_WAIT_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).waitChecks()
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Wait checks passed.")
                exit(0)
            }
            if env["DAYMARK_INTERVAL_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryIntervalChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory interval checks passed.")
                exit(0)
            }
            if env["DAYMARK_OUTCOME_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryOutcomeChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory outcome checks passed.")
                exit(0)
            }
            if env["DAYMARK_RETURN_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).returnWindowChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Return window checks passed.")
                exit(0)
            }
            if env["DAYMARK_IMPACT_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryImpactChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory impact checks passed.")
                exit(0)
            }
            if env["DAYMARK_PRIORITY_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryPriorityChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory priority checks passed.")
                exit(0)
            }
            if env["DAYMARK_INDEX_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryIndexChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory index checks passed.")
                exit(0)
            }
            if env["DAYMARK_FOLLOW_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryFollowChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory following checks passed.")
                exit(0)
            }
            if env["DAYMARK_FIGURE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).figureChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Bilingual figures interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_BRIEF_REVIEW_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).briefReviewChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Brief review interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_CLAIM_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).fileClaimChecks()
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("File claim interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_TOPIC_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryTopicChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory topic map checks passed.")
                exit(0)
            }
            if env["DAYMARK_ATLAS_FIND_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryAtlasChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory atlas interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_QUICK_SEARCH_CHECKS"] == "1" {
                let checks = InteractionChecks(window: window, model: model)
                try await checks.quickSearchChecks(in: out)
                try await checks.searchActionChecks()
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Quick search interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_WIDGET_PLACEMENT_CHECKS"] == "1" {
                let checks = InteractionChecks(window: window, model: model)
                try await checks.widgetPositionStorageChecks()
                try await checks.widgetDragChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Widget placement interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_ANSWER_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryAnswerChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory answer interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_REUSE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryReuseChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory reuse checks passed.")
                exit(0)
            }
            if env["DAYMARK_ORIGIN_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryOriginChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory origin interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_COLLECTION_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryCollectionChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory folder interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_EXTRACTION_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryExtractionChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory extraction interaction checks passed.")
                exit(0)
            }
            if env["DAYMARK_PAPER_RETURN_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).paperReturnChecks()
            }
            if env["DAYMARK_BENCH_NAV"] == "1" {
                try await NavigationBench(model: model, window: window).run()
                exit(0)
            }
            if env["DAYMARK_SHOW_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).showChecks()
            }
            if env["DAYMARK_DIARY_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).diaryChecks()
            }
            if env["DAYMARK_LISTENING_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).listeningChecks()
            }
            if env["DAYMARK_UPDATE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).decisionUpdateChecks()
            }
            if env["DAYMARK_BEFORE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).beforeChecks()
            }
            if env["DAYMARK_TRIAL_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).trialChecks()
            }
            if env["DAYMARK_DAYS_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).daysTogetherChecks()
            }
            if env["DAYMARK_PLAN_B_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).planBChecks(in: out)
            }
            if env["DAYMARK_DISPATCH_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).dispatchPlanChecks()
            }
            if env["DAYMARK_READING_CHECKS"] == "1" {
                let checks = InteractionChecks(window: window, model: model)
                try await checks.widgetStyleChecks()
                try await checks.readingQueueChecks()
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Reading and widget checks passed.")
                exit(0)
            }
            if env["DAYMARK_WATCH_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).watchChecks()
            }
            if env["DAYMARK_FIRST_TASK_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).firstTaskChecks()
            }
            if env["DAYMARK_ROUTE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryRouteChecks(in: out)
                try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
                print("Memory route checks passed.")
                exit(0)
            }
            if env["DAYMARK_MEMORY_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).memoryChecks()
            }
            if env["DAYMARK_WORKSHOP_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).workshopChecks()
            }
            if env["DAYMARK_SIDEBAR_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).moduleBrowserChecks()
                print("Sidebar checks passed.")
            }
            if env["DAYMARK_SIZE_CHECKS"] == "1" {
                try await InteractionChecks(window: window, model: model).widgetStyleChecks()
                print("Widget checks passed.")
            }
            if env["DAYMARK_INTERACTIONS"] == "1" {
                try await InteractionChecks(window: window, model: model).run()
            }
            #endif
            #if DEBUG
            if env["DAYMARK_SUMMARY"] == "1", let run = model.items(AgentRun.self).first(where: { $0.status == .blocked }),
               let profile = model.items(AgentProfile.self).first(where: { $0.provider == .omlx }) {
                let options = WorkerSummary.Options(source: run.id, profile: profile.id, goal: .decision)
                let draft = try WorkerSummary.preview(options, in: model.db)
                let receipt = try WorkerSummary.prepare(options, digest: draft.digest, in: model.db)
                if var answer = try model.db.get(AgentRun.self, id: receipt.agentRunID) {
                    answer.status = .completed
                    answer.output = "Confirm the ferry operator’s spelling before the transcript can be approved."
                    answer.summary = answer.output
                    answer.finishedAt = Date()
                    try model.db.save(answer)
                }
                model.reload()
            }
            if env["DAYMARK_BRIEF"] == "1" {
                let initial = BriefPlan(day: model.now)
                var plan = initial
                plan.intention = "Send a proof that tells the story in eight photographs."
                plan.taskIDs = model.briefing(model.now).suggestions.prefix(3).map(\.id)
                _ = try plan.save(in: model.db, replacing: initial)
                model.reload()
            }
            if env["DAYMARK_PINS"] == "1" {
                let fav = model.items(Note.self).first
                let project = model.projects.first
                let question = model.items(ResearchQuestion.self).first
                var layout = model.prefs
                layout.hiddenWidgets = Set(ModuleID.features).subtracting([.focus, .planner])
                if let question { layout.pin(BoardItem(.research, question.id)) }
                if let fav { layout.pin(BoardItem(.library, fav.id)) }
                if let project { layout.pin(BoardItem(.projects, project.id)) }
                if let task = model.tasks.first(where: { !$0.steps.isEmpty }) { layout.pin(BoardItem(taskID: task.id)) }
                layout.pin(BoardItem(.tasks, TaskViewRule.starters[0].id))
                model.prefs = layout
            }
            #endif
            #if DEBUG
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { ["reading", "saveReading", "reviewReading"].contains($0) }) {
                try ReadingQueueDemo.install(model)
            }
            #endif
            #if DEBUG
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { ["forecastTrial", "forecastReview", "forecastWeek"].contains($0) }) {
                try RenderFixtures.installForecast(model)
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { ["habits","habitCard","habitEdit"].contains($0) }) {
                try RenderFixtures.installHabits(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("goal") }) {
                try RenderFixtures.installGoals(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_PAPER"] == "1" { try RenderFixtures.writePaperExamples(model: model, to: out) }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("canvas") }) {
                try CanvasFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("people") }) {
                try PeopleFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("proof") }) {
                try ProofFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("table") }) {
                try TableFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("writing") }) {
                try WritingFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("claim") }) {
                try FileClaimFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("question") }) {
                try QuestionFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("desk") }) {
                try DeskFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("rehearsal") }) {
                try RehearsalFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("show") }) {
                try ShowFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("diary") }) {
                try DiaryFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("listening") }) {
                try ListeningFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("transform") }) {
                try TransformFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("pack") }) {
                try PackFixtures.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("watch") }) {
                try WatchFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("figures") }) {
                try FigureFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("briefReview") }) {
                try BriefReviewFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("workshop") }) {
                try WorkshopFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("updates") }) {
                try UpdateFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", env["DAYMARK_PAGES"] != nil,
               pageNames.contains(where: { $0.hasPrefix("before") }) {
                _ = try BeforeFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("wait") }) {
                try WaitFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("trial") }) {
                try TrialFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", env["DAYMARK_PAGES"] != nil, pageNames.contains(where: { $0.hasPrefix("return") }) {
                try ReturnFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("days") }) {
                try DaysFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("planB") }) {
                let bookings = pageNames.contains { ["planBReserved", "planBConfirmed", "planBList"].contains($0) }
                try PlanBFixture.install(model, long: env["DAYMARK_LONG"] == "1", bookings: bookings)
            }
            if env["DAYMARK_EMPTY"] != "1", pageNames.contains(where: { $0.hasPrefix("dispatch") }) {
                try ErrandFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_MEMORY_FIXTURE"] == "1" {
                try await MemoryFixture.install(model, long: env["DAYMARK_LONG"] == "1", changes: pageNames.contains("memoryChanges"))
            }
            if env["DAYMARK_PAPER_FIXTURE"] == "1" {
                try PaperReturnFixture.install(model, long: env["DAYMARK_LONG"] == "1")
            }
            if env["DAYMARK_STYLES"] == "1" { try RenderFixtures.widgetStyles(model) }
            if let sizes = env["DAYMARK_SIZES"] { try RenderFixtures.widgetSizes(sizes, model: model) }
            #endif
            for name in pageNames {
                #if DEBUG
                if name.hasPrefix("draft"), env["DAYMARK_EMPTY"] != "1" {
                    try PrivateDraftFixture.install(name, model: model, long: env["DAYMARK_LONG"] == "1")
                }
                if name.hasPrefix("transform"), env["DAYMARK_EMPTY"] != "1" {
                    try await TransformFixture.prepare(name, model: model, long: env["DAYMARK_LONG"] == "1")
                }
                if let (pane, size) = RenderFixtures.pane(name, model: model, width: width, height: height) {
                    let data = try await RenderFixtures.capture(pane, model: model, size: size)
                    try data.write(to: out.appendingPathComponent(name + ".png"))
                    continue
                }
                #endif
                let key: String = switch name {
                case "updatesGrid": "updates"
                case "beforeTask", "beforeRule", "beforeRules", "beforeReviewed", "beforeWeek", "beforeFocus": "before"
                case "waitDelivery", "waitReports", "waitAlternative": "waits"
                case "trialQueue", "trialResults", "trialLosses", "trialDraft": "trials"
                case "returnNew", "returnExample", "returnDetail": "returnWindows"
                case "daysImpact", "daysCompare", "daysPlans": "days"
                case "planBRestricted", "planBList", "planBReserved", "planBConfirmed", "planBThree": "planB"
                case "dispatchVisit", "dispatchMiss", "dispatchReserved", "dispatchList": "dispatch"
                case "watchReview", "watchBaseline", "watchFile", "watchTasks", "watchPending", "watchAdded", "watchCitation": "watchlist"
                case "workshopNotes", "workshopActions", "workshopRoutes", "workshopReview", "workshopHistory",
                     "workshopWidgets", "workshopGlance", "workshopTall", "workshopLarge", "workshopWide": "workshop"
                case "figuresDetail", "figuresReader", "figuresMissing", "figuresUnmatched",
                     "figuresQueue", "figuresApproval", "figuresManual", "figuresSwap": "figures"
                case "briefReviewDetail", "briefReviewReader", "briefReviewMissing", "briefReviewOutside",
                     "briefReviewQueue", "briefReviewAllMissing", "briefReviewNamed": "briefReview"
                case "paperReturnDetail", "paperReturnHistory": "paperReturn"
                case "packDetail", "packAnswer": "packs"
                case "listeningClip": "listening"
                case "transformIntro", "transformInput", "transformResults", "transformWarning", "transformColumns", "transformIdentical": "transforms"
                case "taskBoard", "taskMap", "saved": "tasks"
                case "decisions": "library"
                case "answer", "workerStatus": "agents"
                case "arrange": "dashboard"
                case "writingCompile", "writingVersions", "writingReader", "writingReview", "writingSources", "writingIssue": "writing"
                case "questionOutbox", "questionArchive", "questionChoices": "questions"
                case "forecastTrial", "forecastReview", "forecastWeek": "forecast"
                case "showPlan", "showHistory", "showDraft": "show"
                case "peopleDetail", "peopleDue": "people"
                case "rehearsalStudy", "rehearsalDetail", "rehearsalHistory", "rehearsalLog": "rehearsal"
                case "draftExample", "draftExampleChoices", "draftCompose", "draftPreview", "draftSend", "draftError", "draftReview", "draftChanges", "draftHidden": "drafts"
                case "estimates": "review"
                case "reading": "routines"
                default: name
                }
                guard let m = ModuleID(rawValue: key) else { throw DaymarkError("Unknown preview page " + name) }
                let runID = model.items(AgentRun.self).first { $0.role == .planner }?.id
                var destination = m == .library ? model.items(Note.self).first?.id : name == "answer" ? runID : nil
                if name == "saved" {
                    var rule = TaskViewRule.starters[0].copy(named: "Before lunch")
                    rule.pinned = true
                    rule.maxMinutes = 45
                    destination = try TaskViewStore(database: model.db).save(rule).id
                    model.reload()
                }
                if m == .workshop {
                    #if DEBUG
                    WorkshopFixture.route(name, model: model)
                    #endif
                } else if name == "forecastTrial" || name == "forecastReview" || name == "forecastWeek" {
                    model.go(.forecast, date: Planner().addingDays(1, to: model.now),
                             section: name == "forecastReview" ? .forecastConcerns : name == "forecastTrial" ? .forecastTrial : .main)
                } else if m == .tables, let book = model.items(TableWorkbook.self).first, let item = book.findings.first {
                    model.go(.tables, id: book.id, section: .tableFinding(item.id, "The river path"))
                } else if name == "showPlan" || name == "showHistory" || name == "showDraft" {
                    #if DEBUG
                    ShowFixture.route(name, model: model)
                    #endif
                } else if name == "peopleDetail" || name == "peopleDue" {
                    #if DEBUG
                    if name == "peopleDetail" { model.go(.people, id: PeopleFixture.person(model)?.id) }
                    else { model.go(.people, section: .peopleDue) }
                    #endif
                } else if m == .updates {
                    #if DEBUG
                    UpdateFixture.route(name, model: model)
                    #endif
                } else if m == .before {
                    #if DEBUG
                    BeforeFixture.route(name, model)
                    #endif
                } else if m == .waits {
                    #if DEBUG
                    WaitFixture.route(name, model: model)
                    #endif
                } else if m == .trials {
                    #if DEBUG
                    TrialFixture.route(name, model: model)
                    #endif
                } else if m == .returnWindows {
                    #if DEBUG
                    ReturnFixture.route(name, model: model)
                    #endif
                } else if m == .days {
                    #if DEBUG
                    DaysFixture.route(name, model: model)
                    #endif
                } else if m == .planB {
                    #if DEBUG
                    PlanBFixture.route(name, model: model)
                    #endif
                } else if m == .dispatch {
                    #if DEBUG
                    ErrandFixture.route(name, model: model)
                    #endif
                } else if m == .watchlist {
                    #if DEBUG
                    WatchFixture.route(name, model: model)
                    #endif
                } else if m == .figures {
                    #if DEBUG
                    FigureFixture.route(name, model: model)
                    #endif
                } else if m == .briefReview {
                    #if DEBUG
                    BriefReviewFixture.route(name, model: model)
                    #endif
                } else if m == .paperReturn {
                    #if DEBUG
                    PaperReturnFixture.route(name, model: model)
                    #endif
                } else if m == .writing {
                    #if DEBUG
                    let book = model.items(Manuscript.self).first
                    if name == "writingIssue", let noteID = book?.draft.sources.first?.passage.noteID,
                       var note = model.item(Note.self, id: noteID) {
                        note.body += "\nThe interview continued on another day."
                        try model.db.save(note)
                        model.reload()
                    }
                    let part: PageSection = switch name {
                    case "writingCompile", "writingIssue": .writingCheck
                    case "writingReader": .writingRead
                    case "writingVersions": .writingVersions
                    case "writingReview": .writingReview
                    case "writingSources": .writingSources
                    default: .main
                    }
                    model.go(.writing, id: book?.id, section: part)
                    #endif
                } else if name == "packDetail" || name == "packAnswer" {
                    model.go(.packs, id: model.items(PackReceipt.self).first?.id, section: name == "packAnswer" ? .packAnswer : .main)
                } else if name == "questionChoices" {
                    model.go(.questions, section: .questions(.choices))
                } else if name == "questionOutbox" {
                    model.go(.questions, id: model.questionIndex.outbox.first?.id, section: .questions(.outbox))
                } else if name == "questionArchive" {
                    model.go(.questions, id: model.questionIndex.history.first(where: { $0.state == .collected })?.id,
                             section: .questions(.history))
                } else if name == "rehearsalLog" {
                    model.go(.rehearsal, date: Planner().addingDays(-3, to: model.now), section: .rehearsalLog(nil))
                } else if name == "rehearsalStudy" || name == "rehearsalDetail" || name == "rehearsalHistory" {
                    #if DEBUG
                    let rows = RehearsalFixture.index(model).cards(name == "rehearsalHistory" ? .upcoming : .due)
                    model.go(.rehearsal, id: rows.first?.id, section: name == "rehearsalStudy" ? .rehearsalStart : .main)
                    #endif
                } else if name == "estimates" {
                    #if DEBUG
                    if env["DAYMARK_EMPTY"] != "1" { try RenderFixtures.timeEstimates(model) }
                    #endif
                    model.go(.review, section: .reviewTime)
                } else if name == "reading" {
                    model.go(.routines, section: .readingQueue)
                } else if name == "taskBoard" {
                    #if DEBUG
                    if let examples = model.items(ExamplePack.self).first, examples.tasks.count >= 5 {
                        for index in [1, 2, 4] {
                            if var task = model.item(WorkItem.self, id: examples.tasks[index]) {
                                task.progress = index == 4 ? .hold : .doing
                                try model.db.storeTask(task)
                            }
                        }
                        model.reload()
                    }
                    model.go(.tasks, section: .progressBoard)
                    #endif
                } else if name == "decisions" {
                    #if DEBUG
                    model.openDecisions(try RenderFixtures.decisionHistory(model))
                    #endif
                } else if name == "taskMap" {
                    #if DEBUG
                    let id = try RenderFixtures.taskNetwork(model)
                    model.go(.tasks, id: id, section: .taskMap)
                    #endif
                } else if name == "listeningClip", let audio = model.items(ListeningRecording.self).first, let next = audio.open.first {
                    model.go(.listening, id: audio.id, section: .listeningClip(next.id))
                } else { model.go(m, id: destination, section: name == "workerStatus" ? .workerStatus : .main) }
                model.editingDashboard = name == "arrange"
                try await Task.sleep(for: .milliseconds(440))
                content.layoutSubtreeIfNeeded()
                content.displayIfNeeded()
                guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw DaymarkError("Unable to render window") }
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let data = bitmap.representation(using: .png, properties: [:])
                try data?.write(to: out.appendingPathComponent(name + ".png"))
            }
            try FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent())
            exit(0)
        } catch { fputs("Preview error: \(error)\n", stderr); exit(2) }
    }
}

@main
struct DaymarkApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = DaymarkDelegate()
        app.setActivationPolicy(ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"] == nil ? .regular : .accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
