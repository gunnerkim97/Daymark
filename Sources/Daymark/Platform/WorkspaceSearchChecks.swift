#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// An independent workspace and two connections exercise fast input
    /// while records change. No access to the real workspace or clipboard.
    func workspaceSearchChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview window") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("search.sqlite"))
        let writer = try Database(url: db.url)
        let local = Workspace(database: db)
        let earlier = WorkItem(title: "검토 샘플 A")
        let later = WorkItem(title: "검토 샘플 B")
        try db.save(earlier)
        try db.save(later)
        let note = Note(title: "검토 샘플")
        try db.save(note)
        local.reload()

        func mount(_ scope: WorkspaceSearch.Kind? = nil) async throws -> (SnapshotWindow, NSTextView) {
            local.go(.dashboard)
            local.modal = nil
            let root = CommandPalette(scope: scope).environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let host = NSHostingView(rootView: root)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13700, y: -13700))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(330))
            func editor(_ view: NSView) -> NSTextView? {
                if let text = view as? NSTextView { return text }
                for child in view.subviews { if let match = editor(child) { return match } }
                return nil
            }
            guard let field = editor(host) else { throw DaymarkError("Expected a search field") }
            return (panel, field)
        }

        func type(_ text: String, in field: NSTextView) {
            field.insertText(text, replacementRange: NSRange(location: 0, length: (field.string as NSString).length))
        }
        func submit(in field: NSTextView) async throws {
            field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            try await Task.sleep(for: .milliseconds(450))
        }
        func moveDown(in panel: SnapshotWindow) throws {
            let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
            guard let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                              context: nil, characters: arrow, charactersIgnoringModifiers: arrow,
                                              isARepeat: false, keyCode: 125) else { throw DaymarkError("Could not create Down") }
            panel.sendEvent(down)
        }
        func selected() -> WorkItem? {
            if case .task(let item, let isNew, _) = local.modal, !isNew { return item }
            return nil
        }

        do {
            let (panel, field) = try await mount(.task)
            defer { panel.orderOut(nil) }
            type("검토 샘플", in: field)
            try await Task.sleep(for: .milliseconds(9))
            try await submit(in: field)
            try expect(selected()?.id == later.id, "Quick Return honors the task scope even when a note is an exact match")
        }

        for quick in [false, true] {
            let (panel, field) = try await mount(.task)
            defer { panel.orderOut(nil) }
            type("검토 샘플", in: field)
            try await Task.sleep(for: .milliseconds(quick ? 7 : 270))
            try moveDown(in: panel)
            try await submit(in: field)
            try expect(selected()?.id == earlier.id, quick ? "Down and immediate Return choose the second pending result" :
                       "Down and Return choose the second visible result")
        }

        do {
            let (panel, field) = try await mount(.task)
            defer { panel.orderOut(nil) }
            type("검토 샘플", in: field)
            try await Task.sleep(for: .milliseconds(300))
            try moveDown(in: panel)
            try await key(panel, "j", code: 38, flags: .command)
            try await key(panel, "\u{1b}", code: 53, flags: [])
            try await key(panel, "j", code: 38, flags: .command)
            var edited = earlier
            edited.title = "검토 샘플 A 수정"
            try writer.save(edited)
            try await key(panel, "f", code: 3, flags: [])
            try expect(local.page == .dashboard, "A stale action waits for review after an external edit")
            try await key(panel, "f", code: 3, flags: [])
            try expect(local.page == .focus && local.selection == earlier.id,
                       "Command-J and Escape preserve the second result through a retry")
            try writer.save(earlier)
            try writer.save(later)
            local.reload()
        }

        do {
            let (panel, field) = try await mount()
            defer { panel.orderOut(nil) }
            type("검토 샘플", in: field)
            local.prefs.disabled.insert(.library)
            try await Task.sleep(for: .milliseconds(45))
            try await submit(in: field)
            try expect(selected()?.id == later.id, "Disabling Library hides a pending exact note match")
            local.prefs.disabled.remove(.library)
        }

        do {
            let title = "Catalog project"
            var project = Project(name: title)
            project.milestones = (1...40).map { _ in RoadmapMilestone(title: title, day: local.now) }
            var linked = WorkItem(title: "Order copies")
            linked.projectID = project.id
            try writer.save(project)
            try writer.save(linked)
            local.prefs.disabled.insert(.projects)
            local.reload()
            let (panel, field) = try await mount()
            defer { panel.orderOut(nil) }
            type(title, in: field)
            try await Task.sleep(for: .milliseconds(260))
            try await submit(in: field)
            try expect(selected()?.id == linked.id, "Hidden projects and milestones cannot crowd out a matching task")
            local.prefs.disabled.remove(.projects)
        }

        do {
            let (panel, field) = try await mount()
            defer { panel.orderOut(nil) }
            type("Proof in waiting", in: field)
            try await Task.sleep(for: .milliseconds(260))
            let added = WorkItem(title: "Proof in waiting")
            try writer.save(added)
            try await submit(in: field)
            try expect(selected()?.id == added.id, "A new external task replaces Create on immediate Return")
        }

        do {
            let (panel, field) = try await mount(.task)
            defer { panel.orderOut(nil) }
            type("검토 샘플", in: field)
            try await Task.sleep(for: .milliseconds(250))
            var renamed = later
            renamed.title = "다음 장"
            try writer.save(renamed)
            try await submit(in: field)
            try expect(selected() == nil, "An edited selection never opens a different task at its old position")
            type(renamed.title, in: field)
            try await Task.sleep(for: .milliseconds(6))
            try await submit(in: field)
            try expect(selected()?.id == renamed.id, "The edited task is searchable by its new title")
        }

        do {
            let (panel, field) = try await mount()
            defer { panel.orderOut(nil) }
            type(earlier.title, in: field)
            try await Task.sleep(for: .milliseconds(7))
            field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            type(note.title, in: field)
            try await Task.sleep(for: .milliseconds(270))
            try expect(selected() == nil && local.page == .dashboard, "Further typing cancels a queued Return")
            try await submit(in: field)
            try expect(local.page == .library && local.selection == note.id, "Return opens only the newest query")
        }
    }
}
#endif
