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
            try snapshot(panel, "restored")
            try await submit(panel)
            try expect(opened == 1 && selectedTask() == map.id, "Command-G restores ordinary matches in their original order")
        }
        do {
            let panel = try await mount("Orchard", scope: .task)
            defer { panel.orderOut(nil) }
            try await key(panel, "y", code: 16, flags: .command)
            try await Task.sleep(for: .milliseconds(480))
            try snapshot(panel, "meaning-setup")
            try await submit(panel)
            try expect(opened == 0 && selectedTask() == nil, "Meaning never substitutes a text hit when embeddings are off")
            try await key(panel, "g", code: 5, flags: .command)
            try await submit(panel)
            try expect(opened == 1 && selectedTask() == lens.id, "Connections replaces Meaning without losing the typed query")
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
        if let home = ProcessInfo.processInfo.environment["DAYMARK_CHECK_MEANING_HOME"] {
            try await checkLocalMeaning(in: folder, home: home, database: root.appendingPathComponent("Meaning.sqlite"))
        } else {
            try await shortlistChecks(in: folder)
        }
    }

    private func checkLocalMeaning(in folder: URL, home: String, database: URL) async throws {
        let directory = URL(fileURLWithPath: home).resolvingSymlinksInPath()
        guard directory.lastPathComponent == "home",
              directory.deletingLastPathComponent().lastPathComponent.hasPrefix("daymark-meaning-"),
              LocalQwen.modelFolder.resolvingSymlinksInPath().path == directory
                .appendingPathComponent("Library/Application Support/Daymark/Models").path,
              LocalQwen.status == .installed else { throw DaymarkError("Expected an isolated Qwen helper and home.") }
        let db = try Database(url: database)
        let service = MemoryService(database: db)
        var prefs = MemoryPolicy()
        prefs.enabled = true
        prefs.providers = [.library, .tasks, .projects]
        prefs.embedding = .init(provider: .localQwen)
        try service.configure(prefs)
        let notes = [
            Note(title: "Station arrival", body: "기차역에 도착한 승객은 승강장 옆 보관함에 여행 가방을 맡겼다."),
            Note(title: "Workshop repairs", body: "목재 의자를 고치려면 헐거운 나사를 조여야 한다."),
            Note(title: "Meteor shower", body: "The observatory chose a dark meadow away from city lights to watch shooting stars."),
            Note(title: "Bakery routine", body: "The bakery moved the sourdough beside the stove to improve fermentation.")
        ]
        for note in notes { try db.save(note) }
        let project = Project(name: "Travel")
        try db.save(project)
        var lens = WorkItem(title: "야생 조류 촬영용 망원 렌즈 대여하기")
        lens.projectID = project.id
        var passport = WorkItem(title: "Visit the district office")
        passport.notes = "Renew the passport before it expires and take a new identity photo."
        let tasks = [lens, passport, WorkItem(title: "Call the piano tuner"), WorkItem(title: "빵 반죽 재료 주문하기")]
        for task in tasks { try db.storeTask(task) }
        _ = try service.synchronize()
        let progress = try await service.embedLocally(batches: 20)
        guard progress?.remaining == 0 else { throw DaymarkError("Expected all example passages to be embedded.") }
        let local = Workspace(database: db)
        local.tick()
        let cases: [(String, WorkspaceSearch.Kind, UUID, String)] = [
            ("Where can I leave luggage at the train station?", .note, notes[0].id, "english"),
            ("도시의 불빛을 피해 유성우를 관찰할 장소는 어디인가요?", .note, notes[2].id, "korean"),
            ("Rent equipment to photograph birds from far away", .task, lens.id, "task-english"),
            ("여권이 만료되기 전에 갱신하고 증명사진 찍기", .task, passport.id, "task-korean")
        ]
        for (term, scope, expected, name) in cases {
            local.go(.dashboard)
            local.modal = nil
            var opened = false
            let view = QuickSearchView(size: .init(width: 680, height: 488), initial: "", scope: scope,
                                       prepare: { opened = true; return true }, cancel: {})
            let panel = try await stylePanel(view, in: local)
            defer { panel.orderOut(nil) }
            try await key(panel, "y", code: 16, flags: .command)
            guard let field = findEditor(panel.contentView) else { throw DaymarkError("Missing search field.") }
            for chunk in [String(term.prefix(4)), String(term.dropFirst(4))] {
                field.insertText(chunk, replacementRange: field.selectedRange())
                try await Task.sleep(for: .milliseconds(65))
            }
            try expect(field.string == term, "Meaning accepts live text changes")
            try await Task.sleep(for: .milliseconds(1800))
            guard let content = panel.contentView, let editor = findEditor(content),
                  let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw DaymarkError("Expected the live Meaning panel.")
            }
            editor.insertionPointColor = .clear
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: folder.appendingPathComponent("meaning-" + name + ".png"), options: .atomic)
            try await key(panel, "j", code: 38, flags: .command)
            try expect(findEditor(panel.contentView) == nil, "Actions are available on a live Meaning result")
            try await key(panel, "\u{1b}", code: 53, flags: [])
            guard let returned = findEditor(panel.contentView), returned.string == term else {
                throw DaymarkError("Actions lost the search phrase.")
            }
            returned.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            for _ in 0..<100 where !opened { try await Task.sleep(for: .milliseconds(100)) }
            try await Task.sleep(for: .milliseconds(350))
            if scope == .task {
                guard case .task(let item, false, _) = local.modal else {
                    throw DaymarkError("Expected the original task editor.")
                }
                try expect(opened && item.id == expected, "Meaning opens the exact task for " + name)
            } else {
                try expect(opened && local.page == .library && local.selection == expected,
                           "Meaning opens the exact cross-language note for the " + name + " query")
            }
        }
        try expect(try service.receipts().isEmpty, "Meaning does not log partial search receipts")
    }

    private func findEditor(_ view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let editor = view as? NSTextView { return editor }
        for child in view.subviews { if let editor = findEditor(child) { return editor } }
        return nil
    }
}
#endif
