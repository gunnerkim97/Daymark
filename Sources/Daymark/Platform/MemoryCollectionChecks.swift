#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    /// The injected chooser below returns only synthetic URLs in this
    /// preview's disposable workspace. No system file panel is opened.
    func memoryCollectionChecks(in output: URL) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow,
              window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0,
              ProcessInfo.processInfo.environment["DAYMARK_EMPTY"] == "1",
              model.db.url.lastPathComponent == "Preview.sqlite",
              UUID(uuidString: model.db.url.deletingLastPathComponent().lastPathComponent) != nil,
              let bounds = window.contentView?.bounds else { throw DaymarkError("Use an isolated empty folder preview.") }

        let long = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let directory = model.db.url.deletingLastPathComponent()
        let root = directory.appendingPathComponent(long ? "인쇄소와 함께 만드는 사진집" : "Studio notebook", isDirectory: true)
        let files = FileManager.default
        let memory = MemoryService(database: model.db)
        let prior = long ? "제본소에서 최종 확인을 기다리는 작업" : "Print"
        let selected = long ? "새 인쇄소와 제본 일정을 확인한 메모.md" : "Edition notes.md"
        let path = prior + "/" + selected
        let stock = long ? "면지" : "cotton paper"
        let replacement = long ? "무광 재생지" : "matte recycled stock"
        let project = Project(name: long ? String(repeating: "늦가을 사진 전시와 첫 인쇄본 제작 ", count: 6) : "Harbor portraits")
        let desk = MemoryDesk()
        let first = MemoryCollectionSession(nil, project: project.id, revision: model.revision)
        var target = root

        func write(_ name: String, _ text: String, in folder: URL? = nil) throws {
            let url = (folder ?? root).appendingPathComponent(name, isDirectory: false)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }

        func state(_ session: MemoryCollectionSession) async throws {
            try await Task.sleep(for: .milliseconds(240))
            for _ in 0..<100 {
                if !session.busy, session.plan == nil || session.verifiedRevision == model.revision { return }
                try await Task.sleep(for: .milliseconds(60))
            }
            throw DaymarkError("The folder preview didn’t finish.")
        }

        func host<Content: View>(_ rootView: Content) -> SnapshotWindow {
            let view = rootView.environmentObject(desk).environmentObject(model.memoryShelf)
                .environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let content = NSHostingView(rootView: view)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.workspace = model
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -16_000, y: -16_000))
            panel.orderBack(nil)
            return panel
        }

        func review(_ session: MemoryCollectionSession) async throws -> SnapshotWindow {
            let panel = host(MemoryCollectionSheet(session: session, choose: { target }))
            try await state(session)
            return panel
        }

        func snapshot(_ panel: NSWindow, _ name: String) async throws {
            guard let view = panel.contentView, panel is SnapshotWindow, panel.alphaValue == 0, panel.frame.maxX < 0 else {
                throw DaymarkError("Expected a hidden folder window.")
            }
            try await Task.sleep(for: .milliseconds(410))
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw DaymarkError("Couldn’t capture folder review.")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
            print("Captured \(name), \(view.bounds)")
            fflush(stdout)
        }

        func page(_ name: String) async throws {
            let width = bounds.width < 700 ? bounds.width - 34 : min(bounds.width - 120, 930)
            let view = MemorySourcesPage(folders: true)
                .environmentObject(desk).environmentObject(model.memoryShelf)
                .environment(\.narrowPage, width < 760)
                .padding(18).frame(width: width, height: bounds.height - 110, alignment: .top)
            let bytes = try await RenderFixtures.capture(AnyView(view), model: model, size: .zero)
            try bytes.write(to: output.appendingPathComponent(name + ".png"))
        }

        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.documents, .projects]
        policy.embedding = .init(provider: .off)
        policy.allowTools = true
        try memory.configure(policy)
        try model.db.save(project)
        model.reload()
        model.go(.memory, section: .memorySources)
        for _ in 0..<120 {
            if model.memoryShelf.overview != nil && !model.memoryShelf.updating { break }
            try await Task.sleep(for: .milliseconds(45))
        }
        try await snapshot(window, "sources")
        let horizontal = model.prefs.layout == .horizontal || model.prefs.layout == .automatic && bounds.width < 880
        let sidebar = !horizontal && !model.sidebarCollapsed && bounds.width >= 735
        let left: CGFloat = sidebar ? (bounds.width < 1010 ? 181 : 208) : 0
        let width = bounds.width - left
        let inset: CGFloat = width >= 940 ? 30 : width < 660 ? 17 : 24
        let margin = max(inset, (width - 1370) / 2)
        let top: CGFloat = sidebar ? 141 : horizontal ? 177 : 165
        try await click(window, x: left + margin + 172, y: bounds.height - top)
        try await snapshot(window, "emptyPage")
        try await page("empty")
        let importer = host(MemorySheet(panel: .files))
        defer { importer.orderOut(nil) }
        try await snapshot(importer, "import")
        try await click(importer, x: 118, y: 245)
        try await snapshot(importer, "fromImport")
        importer.orderOut(nil)
        try write(path, long ? "전시 일정\n사진집은 \(stock)를 사용한다.\n첫 인쇄는 80부." :
                    "Edition plan\nHarbor uses \(stock).\nReserve 80 copies for opening night.")
        try write("labels.txt", "Keep the label close to each frame.")
        try write("Interview/outline.md", "Mina coordinates each interview.")
        try write("Show dates.md", "Opening night is Friday.")
        try write("wall.md", "Spacing is 36 cm.")
        try write("secret.md", "FILTERED")
        let firstWindow = try await review(first)
        defer { firstWindow.orderOut(nil) }
        try await snapshot(firstWindow, "start")
        try await key(firstWindow, "\r", code: 36, flags: [])
        try await state(first)
        try await snapshot(firstWindow, "initial")
        try expect(first.plan?.rows.count == 5 && first.selected.isEmpty, "Initial folder preview selects nothing")
        try expect(try memory.collections().isEmpty, "Folder inspection alone saves no workspace records")
        try await click(firstWindow, x: 66, y: 367)
        try expect(first.selected.count == 5, "Select only the available files shown")
        try await key(firstWindow, "\r", code: 36, flags: [])
        try expect(first.step == .confirm, "Return opens a separate confirmation")
        try await snapshot(firstWindow, "initialReview")
        try await key(firstWindow, "\u{1b}", code: 53, flags: [])
        try expect(first.step == .files && first.selected.count == 5, "Escape returns to the same selection")
        try await key(firstWindow, "\r", code: 36, flags: [])
        try await key(firstWindow, "\r", code: 36, flags: .command)
        try await state(first)
        try expect(first.finished, "Command Return applies reviewed copies")
        firstWindow.orderOut(nil)
        let folders = try memory.collections()
        guard let previous = folders.first else { throw DaymarkError("No first folder") }
        try expect(previous.files == 5 && previous.projectID == project.id, "Folder count and project survive the write")
        let rows = try model.db.all(MemoryFile.self)
        guard let original = rows.first(where: { $0.name.hasSuffix(path) }) else { throw DaymarkError("Missing edition notes.") }
        try write(path, long ? "전시 일정\n사진집은 \(replacement)를 사용한다.\n첫 인쇄는 120부." :
                    "Edition plan\nHarbor uses \(replacement).\nReserve 120 copies for opening night.")
        try write("labels.txt", "Align each label on the left edge of the frame.")
        try write("Notice.md", "Doors open at five.")
        try write("Extra dates.md", "Opening night is Friday.")
        try files.removeItem(at: root.appendingPathComponent("wall.md"))
        let another = directory.appendingPathComponent("Walking tour", isDirectory: true)
        for i in 0..<12 { try write("Guide \(i + 1).md", "Tour \(i)", in: another) }
        let additional = try memory.previewCollection(another)
        try memory.applyCollection(additional, selected: Set(additional.rows.map(\.id)))
        model.reload()
        try await page("folders")
        try await snapshot(window, "foldersPage")
        let session = MemoryCollectionSession(previous, project: nil, revision: model.revision)
        let panel = try await review(session)
        defer { panel.orderOut(nil) }
        try await snapshot(panel, "compare")
        target = directory.appendingPathComponent("Wrong", isDirectory: true).appendingPathComponent(root.lastPathComponent, isDirectory: true)
        try write("labels.txt", "Different document", in: target)
        try await key(panel, "\r", code: 36, flags: [])
        try await state(session)
        try expect(session.plan == nil && session.error != nil, "Reject a different folder with the same name")
        try await snapshot(panel, "wrong")
        target = root
        try await key(panel, "\r", code: 36, flags: [])
        try await state(session)
        try await snapshot(panel, "files")
        guard let plan = session.plan, let row = plan.rows.first(where: { $0.id == original.id }) else {
            throw DaymarkError("Missing comparison")
        }
        try expect(row.status == .changed && plan.rows.filter(\.selectable).count == 3, "Two replacements and one addition are available")
        try expect(plan.rows.contains { $0.status == .ambiguous } && plan.rows.contains { $0.status == .missing },
                   "Keep uncertain matches and missing copies separate")
        session.filter(.changed)
        try await snapshot(panel, "changed")
        try expect(session.visible.count == 2 && session.visible.allSatisfy { $0.status == .changed },
                   "A scan detail count opens the matching status")
        try await click(panel, x: 67, y: 397)
        try expect(session.status == nil, "All files restores the file groups")
        try await key(panel, "f", code: 3, flags: .command)
        guard let field = panel.firstResponder as? NSTextView, field.isFieldEditor else {
            throw DaymarkError("Expected the folder path filter to receive focus.")
        }
        field.insertText("labels", replacementRange: field.selectedRange())
        try await snapshot(panel, "filter")
        try expect(session.visible.map(\.relativeName) == ["labels.txt"] && session.count(.all) == 1,
                   "Command F filters paths and counts together")
        try await click(panel, x: 66, y: 367)
        try expect(session.chosen.map(\.relativeName) == ["labels.txt"], "Select available obeys the path filter")
        session.term = "notice"
        try await snapshot(panel, "hiddenChoice")
        try await click(panel, x: 405, y: 28)
        try expect(session.section == .picked && session.term.isEmpty && session.visible.map(\.relativeName) == ["labels.txt"],
                   "The selected count brings back choices hidden by a filter")
        try await click(panel, x: 33, y: 328)
        try expect(session.selected.isEmpty, "A filtered choice can be cleared without a write")
        try await click(panel, x: 214, y: 397)
        try expect(session.section == .review && session.visible.count == 2, "Issues filters to ambiguous and missing copies")
        try await click(panel, x: 150, y: 326)
        try expect(session.currentRow?.status == .ambiguous, "Opening an ambiguous candidate keeps it view only")
        try await snapshot(panel, "ambiguous")
        try await key(panel, "]", code: 30, flags: .command)
        try expect(session.currentRow?.status == .missing, "Missing items show the saved version")
        try await snapshot(panel, "missing")
        try await key(panel, "\u{1b}", code: 53, flags: [])
        try expect(session.selected.isEmpty, "Inspecting missing copies leaves the selection empty")
        try await click(panel, x: 136, y: 397)
        try expect(session.section == .ready && session.visible.count == 3, "Available filters to actionable changes")
        try await click(panel, x: 33, y: 328)
        try expect(session.selected.count == 1, "A checkbox selects just one file")
        try await click(panel, x: 322, y: 397)
        try expect(session.section == .picked && session.visible.count == 1, "Selected shows the checked file")
        try await click(panel, x: 33, y: 328)
        try expect(session.selected.isEmpty && session.visible.isEmpty, "Deselecting the last file empties Selected")
        try await click(panel, x: 54, y: 397)
        try expect(session.section == .all && session.visible.count == 7, "All restores the complete review")
        try await click(panel, x: 150, y: 326)
        try expect(session.currentRow?.id == plan.rows.first?.id, "A row opens its exact file comparison")
        try await key(panel, "]", code: 30, flags: .command)
        try expect(session.currentRow?.id == plan.rows[1].id, "Command right bracket advances the comparison")
        try await key(panel, "[", code: 33, flags: .command)
        try expect(session.currentRow?.id == plan.rows.first?.id, "Command left bracket returns to the previous file")
        if session.currentRow?.id != row.id { try await key(panel, "]", code: 30, flags: .command) }
        try await snapshot(panel, "diff")
        try await click(panel, x: 343, y: 397)
        try await snapshot(panel, "spacing")
        try await click(panel, x: 270, y: 397)
        try await snapshot(panel, "quotes")
        try await key(panel, "\r", code: 36, flags: [])
        try expect(session.selected == [original.id], "Select one replacement from its comparison")
        try await key(panel, "\u{1b}", code: 53, flags: [])
        try expect(session.step == .files, "Escape exits detail without losing the selection")
        try await snapshot(panel, "chosen")
        try await key(panel, "\r", code: 36, flags: [])
        try await snapshot(panel, "approval")
        try await key(panel, "\r", code: 36, flags: .command)
        try await state(session)
        try expect(session.finished, "Confirming one changed document succeeds")
        let reopened = try Database(url: model.db.url)
        try expect(try reopened.get(MemoryFile.self, id: original.id)?.text.contains(replacement) == true,
                   "The original document identifier points to the approved copy after reopening")
        try expect(try reopened.all(MemoryFile.self).first { $0.name.hasSuffix("/labels.txt") }?.text ==
                   "Keep the label close to each frame.", "A skipped change leaves its saved text alone")
        try expect(try reopened.all(MemoryFile.self).count == 17, "No unselected additions or removals")
        try expect(!files.fileExists(atPath: root.appendingPathComponent("wall.md").path), "A missing original stays missing on disk")
        panel.orderOut(nil)

        guard let latest = try memory.collections(project: project.id).first else { throw DaymarkError("Missing updated folder") }
        let stale = MemoryCollectionSession(latest, project: nil, revision: model.revision)
        let blocker = try await review(stale)
        defer { blocker.orderOut(nil) }
        try await key(blocker, "\r", code: 36, flags: [])
        try await state(stale)
        try await click(blocker, x: 66, y: 367)
        try expect(stale.selected.count == 2, "Only remaining changes enter the next selection")
        try await key(blocker, "\r", code: 36, flags: [])
        try expect(stale.step == .confirm, "A second review remains separate from the first")
        try write("Notice.md", "Revised before approval")
        try await key(blocker, "\r", code: 36, flags: .command)
        try await state(stale)
        try expect(!stale.finished && stale.plan == nil && stale.error != nil, "A late disk edit forces a fresh comparison")
        try await snapshot(blocker, "stale")
        for i in 0..<121 { try write("Guide \(i + 1).md", "Day \(i)") }
        try await key(blocker, "\r", code: 36, flags: [])
        try await state(stale)
        try expect(stale.plan?.incomplete == true, "More than 120 eligible documents marks a partial scan")
        try await snapshot(blocker, "partial")
        guard let thirtieth = stale.plan?.rows.dropFirst(29).first else { throw DaymarkError("Expected many candidate files.") }
        stale.inspect(thirtieth)
        try await snapshot(blocker, "far")
        try await key(blocker, "\u{1b}", code: 53, flags: [])
        try expect(stale.lastViewed == thirtieth.id, "A long review keeps the last file as its return point")
        try await snapshot(blocker, "resumed")
        try reopened.save(original)
        model.reload()
        try await state(stale)
        try expect(stale.plan == nil && stale.error != nil, "A workspace edit clears previously displayed contents")
        try await snapshot(blocker, "workspaceChanged")
        blocker.orderOut(nil)

        var settings = try MemoryPolicy.current(model.db)
        settings.providers.remove(.documents)
        try memory.configure(settings)
        model.reload()
        try await page("disabled")
        try expect(try memory.sources().allSatisfy { $0.key.kind != MemoryFile.kind },
                   "Disabling Imported files removes all file evidence")
        try expect(try reopened.all(MemoryFile.self).count == 17, "Removing access preserves the underlying copies")
    }
}
#endif
