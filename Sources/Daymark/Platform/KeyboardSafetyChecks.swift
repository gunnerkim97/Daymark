#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// Exercise shortcuts after the controls have changed while the same
    /// button stays mounted. All records and windows are private fixtures.
    func keyboardSafetyChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview window") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Database(url: root.appendingPathComponent("shortcuts.sqlite"))
        var outline = WorkItem(title: "Prepare the report")
        outline.duration = 80
        outline.priority = 2
        outline.steps = ["Research", "Write", "Check"].map(Step.init(title:))
        let other = WorkItem(title: "Review notes")
        try source.save(outline)
        try source.save(other)
        let local = Workspace(database: source)
        let planner = Planner()
        let tomorrow = planner.addingDays(1, to: local.now)
        guard local.isPreview, let item = local.item(WorkItem.self, id: outline.id) else {
            throw DaymarkError("Missing shortcut fixture")
        }

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13700, y: -13700))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(430))
            return panel
        }

        do {
            var chosen: PlannerChange?
            var review: PlannerSlotReview?
            let slot = try await host(PlannerSlotSheet(task: item, date: tomorrow, hours: 540..<1020) {
                chosen = $0
                review = $1
                return true
            })
            defer { slot.orderOut(nil) }
            try await click(slot, x: 395, y: slot.frame.height - 186)
            try await click(slot, x: 154, y: slot.frame.height - 108)
            try await key(slot, "\r", code: 36, flags: [])
            let expected = PlannerChange(item, day: tomorrow, minute: nil, duration: 60)
            try expect(chosen == expected && review?.suggestion == nil, "Return uses Date only and the edited duration")
        }

        do {
            var reviewed: ([PlannerChange], PlannerRequest)?
            let preview = try await host(PlannerPreviewSheet(date: tomorrow, initialHours: 540..<1020) {
                reviewed = ($0, $1)
                return true
            })
            defer { preview.orderOut(nil) }
            try await click(preview, x: 29, y: 239)
            try await key(preview, "\r", code: 36, flags: [])
            guard let (changes, request) = reviewed else { throw DaymarkError("No plan submitted") }
            try expect(changes.map(\.id) == [other.id] && request.excluded == [item.id], "Return excludes the unchecked suggestion")
            try planner.applyReviewed(changes, request: request, to: source)
            local.reload()
            try expect(local.item(WorkItem.self, id: item.id) == item &&
                       local.item(WorkItem.self, id: other.id) == changes.first?.after, "Planner persists only the reviewed block")
        }

        do {
            func editor(_ view: NSView) -> NSTextView? {
                if let text = view as? NSTextView, text.string == "Research" { return text }
                for child in view.subviews { if let match = editor(child) { return match } }
                return nil
            }
            let split = try await host(TaskDivisionSheet(item))
            defer { split.orderOut(nil) }
            try await click(split, x: 190, y: 426)
            try await click(split, x: 95, y: 308)
            guard let body = split.contentView, let field = editor(body) else { throw DaymarkError("Missing first part") }
            field.insertText("자료 조사", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
            try await Task.sleep(for: .milliseconds(360))
            try await key(split, "\r", code: 36, flags: .command)
            let reopened = try Database(url: source.url)
            let parts = try reopened.all(WorkItem.self).filter { $0.part?.originalID == item.id }
                .sorted { ($0.part?.number ?? 0) < ($1.part?.number ?? 0) }
            try expect(parts.map(\.title) == ["자료 조사", "Write", "Check"] && parts.map(\.duration) == [27, 27, 26],
                       "Command-Return preserves the renamed step and the complete split after reconnect")
        }

        do {
            guard let task = try source.get(WorkItem.self, id: other.id) else { throw DaymarkError("Missing checklist task") }
            let steps = try await host(AgentSteps(task: task, steps: ["Proof", "Send"]))
            defer { steps.orderOut(nil) }
            for module in [ModuleID.tasks, .agents] {
                local.prefs.disabled.insert(module)
                try await Task.sleep(for: .milliseconds(240))
                try await key(steps, "\r", code: 36, flags: [])
                try expect(try source.get(WorkItem.self, id: task.id) == task, "Return cannot add steps with \(module.title) disabled")
                local.prefs.disabled.remove(module)
            }
            try await Task.sleep(for: .milliseconds(240))
            try await click(steps, x: 32, y: steps.frame.height - 100)
            try await key(steps, "\r", code: 36, flags: [])
            let saved = try source.get(WorkItem.self, id: task.id)
            try expect(saved?.steps.map(\.title) == ["Send"], "Return adds only checked steps after re-enabling both modules")
        }
    }
}
#endif
