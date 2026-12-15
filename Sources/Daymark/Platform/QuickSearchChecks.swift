#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func quickSearchChecks(in folder: URL) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow,
              window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0 else {
            throw DaymarkError("Expected an isolated search preview.")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("QuickSearch.sqlite"))
        let writer = try Database(url: db.url)
        var policy = MemoryPolicy()
        policy.providers = [.tasks, .library, .research]
        policy.enabled = true
        policy.embedding = .init(provider: .off)
        try db.save(policy)

        // Two literal matches are linked to one another. Their neighbors
        // have distinct titles so a graph lookup is needed to reach them.
        let lens = WorkItem(title: "Reserve the macro lens")
        var guide = WorkItem(title: "Orchard field guide")
        guide.day = Planner().addingDays(2, to: Date())
        guide.duration = 45
        guide.waitsFor = [lens.id]
        let map = WorkItem(title: "Proof the orchard map")
        let photos = Note(title: "Blossom contact sheets", body: "Use frames 12 and 18 for the opening spread.")
        var survey = Note(title: "Orchard survey", body: "Canopy measurements for the north row.")
        survey.taskID = guide.id
        survey.links = [photos.id]
        let question = ResearchQuestion(title: "Which trees flower first?", taskID: guide.id)
        let visit = WorkItem(title: "농장에 연락해 방문 일정 잡기")
        let morning = Note(title: "동쪽 과수원 아침 사진 모음")
        var flowering = WorkItem(title: "배나무 개화 시기 확인")
        flowering.waitsFor = [visit.id]
        var fieldNotes = Note(title: "배나무 관찰 일지", body: "아침 햇빛이 드는 동쪽 가지부터 꽃이 피었다.")
        fieldNotes.taskID = flowering.id
        fieldNotes.links = [morning.id]
        for item in [lens, guide, map, visit, flowering] { try db.storeTask(item) }
        try db.save(photos)
        try db.save(survey)
        try db.save(question)
        try db.save(morning)
        try db.save(fieldNotes)
        try MemoryService(database: db).synchronize()
        let local = Workspace(database: db)
        local.tick()
        for _ in 0..<100 where local.memoryShelf.updating { try await Task.sleep(for: .milliseconds(60)) }
        let page = await local.graphSearchPage("Orchard", limit: 24)
        try expect(page.status == .ready && Set(page.results.map(\.hit.id)) == [lens.id, guide.id, photos.id, survey.id, question.id],
                   "Quick search resolves visible graph neighbors and their exact destinations")

        var opened = 0, cancelled = 0
        let size = CGSize(width: 680, height: 488)
        func mount(_ text: String = "Orchard", scope: WorkspaceSearch.Kind? = nil, linkedOnly: Bool = false) async throws -> SnapshotWindow {
            local.go(.dashboard)
            local.modal = nil
            opened = 0
            cancelled = 0
            let view = QuickSearchView(size: size, initial: text, scope: scope, linkedOnly: linkedOnly,
                                       prepare: { opened += 1; return true }, cancel: { cancelled += 1 })
            let panel = try await stylePanel(view, in: local)
            try await Task.sleep(for: .milliseconds(260))
            return panel
        }
        func field(_ view: NSView?) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            for child in view?.subviews ?? [] { if let text = field(child) { return text } }
            return nil
        }
        func submit(_ panel: SnapshotWindow) async throws {
            guard let editor = field(panel.contentView) else { throw DaymarkError("Expected a search field.") }
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            try await Task.sleep(for: .milliseconds(500))
        }
        func selectedTask() -> UUID? {
            guard case .task(let item, false, _) = local.modal else { return nil }
            return item.id
        }
        func moveDown(_ panel: SnapshotWindow, _ rows: Int) async throws {
            let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
            for _ in 0..<rows {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                  context: nil, characters: arrow, charactersIgnoringModifiers: arrow,
                                                  isARepeat: false, keyCode: 125) else { throw DaymarkError("Missing Down key.") }
                panel.sendEvent(event)
                try await Task.sleep(for: .milliseconds(45))
            }
        }
        func snapshot(_ panel: SnapshotWindow, _ name: String) throws {
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0,
                  let host = panel.contentView, host.bounds.size == size else {
                throw DaymarkError("Unexpected quick search preview size.")
            }
            let editor = field(host)
            let color = editor?.insertionPointColor
            editor?.insertionPointColor = .clear
            if let editor { editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0)) }
            defer { if let color { editor?.insertionPointColor = color } }
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw DaymarkError("Could not capture the search preview.")
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw DaymarkError("Could not save the search preview.")
            }
            try png.write(to: folder.appendingPathComponent("search-" + name + ".png"), options: .atomic)
        }
        do {
            let panel = try await mount()
            defer { panel.orderOut(nil) }
            try snapshot(panel, "all")
            try await key(panel, "g", code: 5, flags: .command)
            try snapshot(panel, "linked")
            try await key(panel, "g", code: 5, flags: .command)
            try await moveDown(panel, 2)
            try await submit(panel)
            try expect(opened == 1 && selectedTask() == map.id, "Command-G restores ordinary matches in their original order")
        }
        // Test actual row destinations. Offscreen SwiftUI windows need not
        // publish every LazyVStack child in the accessibility hierarchy.
        do {
            let panel = try await mount()
            defer { panel.orderOut(nil) }
            try await moveDown(panel, 5)
            try await submit(panel)
            try expect(opened == 1 && (local.selection == photos.id || local.selection == question.id || selectedTask() == lens.id),
                       "The sixth result is a linked record beyond the three direct matches")
        }
        do {
            let panel = try await mount()
            defer { panel.orderOut(nil) }
            try await moveDown(panel, 6)
            try await submit(panel)
            try expect(opened == 1 && local.modal?.id == "selection", "Three direct and five linked matches yield six distinct rows")
        }
        do {
            let panel = try await mount(scope: .task)
            defer { panel.orderOut(nil) }
            try await key(panel, "g", code: 5, flags: .command)
            try await submit(panel)
            try expect(opened == 1 && selectedTask() == lens.id, "Command-G limits the list to graph connections in the task scope")
        }
        do {
            let panel = try await mount()
            defer { panel.orderOut(nil) }
            try await key(panel, "\u{1b}", code: 53, flags: [])
            try expect(cancelled == 1 && opened == 0 && local.modal == nil, "Escape cancels without activating Daymark")
        }
        do {
            let panel = try await mount(scope: .task)
            defer { panel.orderOut(nil) }
            try snapshot(panel, "tasks")
            try await key(panel, "j", code: 38, flags: .command)
            try snapshot(panel, "actions")
            try expect(field(panel.contentView) == nil && opened == 0,
                       "Command-J opens the action panel without switching apps")
            try await key(panel, "\u{1b}", code: 53, flags: [])
            try expect(cancelled == 0 && field(panel.contentView)?.string == "Orchard", "Escape returns from actions to the search results")
            try await submit(panel)
            try expect(opened == 1 && selectedTask() == guide.id, "Return opens the selected literal task exactly once")
        }
        do {
            let panel = try await mount("배나무")
            defer { panel.orderOut(nil) }
            try snapshot(panel, "korean")
            try await moveDown(panel, 2)
            try await submit(panel)
            try expect(opened == 1 && (selectedTask() == visit.id || local.selection == morning.id), "Korean queries follow graph links")
        }
        do {
            let panel = try await mount("Canopy", scope: .task, linkedOnly: true)
            defer { panel.orderOut(nil) }
            try await submit(panel)
            try expect(opened == 1 && selectedTask() == guide.id, "Return follows a note passage to its linked task")
        }
        do {
            let panel = try await mount("Canopy", scope: .task, linkedOnly: true)
            defer { panel.orderOut(nil) }
            let current = await local.graphSearch("Canopy", only: .task)
            try expect(current.first?.hit.id == guide.id, "The link is visible before an external edit")
            survey.taskID = nil
            try writer.save(survey)
            try expect(!page.results.contains { $0.isCurrent(in: local) }, "A second connection invalidates graph actions")
            try await submit(panel)
            try expect(opened == 0 && local.modal == nil && local.page == .dashboard,
                       "Removing the link immediately before Return cannot open a stale result")
        }
        for _ in 0..<100 where local.memoryShelf.updating { try await Task.sleep(for: .milliseconds(60)) }
    }
}
#endif
