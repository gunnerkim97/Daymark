#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

/// Offscreen AppKit/SwiftUI timings on a fresh preview workspace. No event
/// taps or foreground activation. This deliberately excludes networking.
@MainActor
struct NavigationBench {
    let model: Workspace
    let window: NSWindow
    private var host: NSView { window.contentView! }
    private var uptime: UInt64 { DispatchTime.now().uptimeNanoseconds }
    private func fixture() throws {
        let now = model.now
        let planner = Planner()
        let groups = (1...24).map { Project(name: "Studio \($0)") }
        try model.db.transaction {
            for project in groups { try model.db.save(project) }
            for i in 0..<10_000 {
                var task = WorkItem(title: "Check images for the print run \(i)")
                task.notes = String(repeating: "Ask the printer for page proofs. ", count: i % 8)
                task.projectID = groups[i % groups.count].id
                task.priority = i % 4
                task.tags = ["tag\(i % 16)", "editorial"]
                task.duration = 15 + i % 120
                if i % 4 != 1 { task.day = planner.addingDays((i % 63) - 39, to: now) }
                if i % 3 == 0, task.day != nil { task.minute = 480 + (i % 540) }
                if i % 7 == 0 { task.steps = [Step(title: "진행 상태 확인"), Step(title: "Compare with prior run")] }
                if i % 5 != 0 && i % 7 != 0 { task.completedAt = planner.addingDays(-(i % 365), to: now) }
                try model.db.save(task)
                if i % 2 == 0 {
                    var note = Note(title: "Production note \(i)", body: "[[Production note \((i + 2) % 10_000)]]\n"
                                    + String(repeating: "Field tests at the print shop. ", count: 35))
                    note.taskID = task.id
                    note.tags = task.tags
                    try model.db.save(note)
                }
            }
        }
        model.reload()
        precondition(model.tasks.count == 10_000 && model.items(Note.self).count == 5_000)
    }

    private func flush() {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        CATransaction.flush()
    }

    // Include one short event-loop turn and both synchronous layout passes.
    // The pause between samples is outside the measured interval.
    private func sample(_ label: String, _ action: () -> Void) async throws {
        let start = uptime
        action()
        flush()
        try await Task.sleep(for: .milliseconds(1))
        flush()
        let elapsed = Double(uptime - start) / 1_000_000
        print(label, String(format: "%.2f", elapsed))
        fflush(stdout)
        try await Task.sleep(for: .milliseconds(125))
    }

    func run() async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory,
              window.frame.maxX < 0, window.frame.maxY < 0, window.alphaValue == 0,
              model.db.url.lastPathComponent == "Preview.sqlite", model.tasks.isEmpty,
              model.items(Note.self).isEmpty else { throw DaymarkError("Expected an empty, hidden preview") }
        defer { try? FileManager.default.removeItem(at: model.db.url.deletingLastPathComponent()) }
        try fixture()
        print("Loaded 10,000 tasks and 5,000 notes. Elapsed times in milliseconds.")
        fflush(stdout)
        try await sample("dashboard-cold") { model.go(.dashboard) }
        for _ in 0..<5 {
            for page in [ModuleID.tasks, .library, .dashboard] {
                try await sample(page.rawValue) { model.go(page) }
            }
        }
        try await sample("tasks") { model.go(.tasks) }
        for _ in 0..<5 {
            try await sample("minute") { model.now.addTimeInterval(60) }
        }
        func textFields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap(textFields)
        }
        let fields = textFields(host)
        guard let field = fields.first(where: { $0.placeholderString == "Add a task" }),
              window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView else {
            throw DaymarkError("Missing quick-add field")
        }
        try await Task.sleep(for: .milliseconds(250))
        for character in "Calendar" {
            try await sample("quick") {
                editor.insertText(String(character), replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
            }
        }
        guard editor.string == "Calendar" else { throw DaymarkError("Quick-add input did not reach the field") }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(300))
        guard let saved = model.tasks.first(where: { $0.title == "Calendar" }),
              try Database(url: model.db.url).get(WorkItem.self, id: saved.id)?.title == "Calendar" else {
            throw DaymarkError("Return did not persist the typed title")
        }
        print("Quick-add saved and reopened the typed title.")
    }
}
#endif
