#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// Return must submit the latest checkboxes, even after a sheet changes
    /// its height. Use only temporary databases and an injected destination.
    func archiveChecks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try Database(url: root.appendingPathComponent("Source.sqlite"))
        let target = try Database(url: root.appendingPathComponent("Target.sqlite"))
        let project = Project(name: "Field guide")
        var task = WorkItem(title: "Check the proof")
        task.projectID = project.id
        task.notes = "Crop the cover"
        task.day = Calendar.current.startOfDay(for: model.now)
        task.reminder = 10
        var done = WorkItem(title: "Prepare images")
        done.projectID = project.id
        done.completedAt = model.now
        var note = Note(title: "Layout", body: "Check the caption")
        note.taskID = task.id
        try source.save(project)
        try source.storeTask(task)
        try source.storeTask(done)
        try source.save(note)

        func panel<V: View>(_ content: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: content.environmentObject(model)
                .frame(width: 548, height: 540, alignment: .top).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let result = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                        styleMask: [.borderless], backing: .buffered, defer: false)
            result.isReleasedWhenClosed = false
            result.alphaValue = 0
            result.contentView = host
            result.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            result.orderBack(nil)
            try await Task.sleep(for: .milliseconds(460))
            return result
        }
        let snapshot = try ArchiveIO.workspace(in: source)
        let disabled: Set<ModuleID> = [.projects, .library]
        do {
            var selected = Set<ArchiveSection>()
            let sheet = try await panel(ArchiveExportReview(export: snapshot, disabled: disabled) { selected = $0 })
            defer { sheet.orderOut(nil) }
            try await key(sheet, "\r", code: 36, flags: [])
            try expect(selected == [.tasks], "Disabled modules start unchecked in workspace exports")
            try await click(sheet, x: 40, y: 540 - 142)
            try await key(sheet, "\r", code: 36, flags: [])
            try expect(selected == [.projects, .tasks], "Return exports only the checked categories")
            try await click(sheet, x: 298, y: 540 - 142)
            try await key(sheet, "\r", code: 36, flags: [])
            try expect(selected == [.projects], "Return drops an unchecked task category")
        }
        do {
            var added = 0
            let plan = try ArchiveIO.preview(snapshot.data(), format: .json, in: target)
            let sheet = try await panel(ArchiveReview(preview: plan, filename: "Workspace.json", disabled: disabled,
                                                      alerts: true) { count, _ in added = count })
            defer { sheet.orderOut(nil) }
            try await key(sheet, "\r", code: 36, flags: [])
            for _ in 0..<30 where added == 0 { try await Task.sleep(for: .milliseconds(60)) }
            let tasks = try target.all(WorkItem.self)
            try expect(added == 2 && tasks.count == 2 && tasks.allSatisfy { $0.reminder == nil },
                       "Import adds enabled categories without activating reminders")
        }
        do {
            let notes = try Database(url: root.appendingPathComponent("Notes.sqlite"))
            let plan = try ArchiveIO.preview(snapshot.data(), format: .json, in: notes)
            var added = 0
            let sheet = try await panel(ArchiveReview(preview: plan, filename: "Workspace.json", disabled: [.projects],
                                                      alerts: true) { count, _ in added = count })
            defer { sheet.orderOut(nil) }
            try await click(sheet, x: 42, y: 540 - 120)
            try await key(sheet, "\r", code: 36, flags: [])
            for _ in 0..<30 where added == 0 { try await Task.sleep(for: .milliseconds(60)) }
            let imported = try notes.all(Note.self)
            let tasks = try notes.all(WorkItem.self)
            try expect(added == 1 && imported.map(\.id) == [note.id] && tasks.isEmpty,
                       "Import receipt and saved records reflect the latest deselection")
        }
        do {
            var output: URL?
            let choices = try ProjectFolder(in: source, includeLibrary: true)
            let sheet = try await panel(ArchiveProjectFolder(snapshot: choices, location: { root }) { output = $0 })
            defer { sheet.orderOut(nil) }
            try await click(sheet, x: 42, y: 540 - 168) // Project
            try await click(sheet, x: 30, y: 540 - 218) // Completed work
            try await click(sheet, x: 216, y: 540 - 218) // Task notes
            try await key(sheet, "\r", code: 36, flags: [])
            try await Task.sleep(for: .milliseconds(430))
            try expect(output == nil, "Project folder waits for file review")
            try await click(sheet, x: 40, y: 540 - 195) // Linked note
            try await key(sheet, "\r", code: 36, flags: [])
            for _ in 0..<30 where output == nil { try await Task.sleep(for: .milliseconds(60)) }
            guard let output else { throw DaymarkError("The project folder was not written.") }
            let dir = output.appendingPathComponent("Projects")
            let pages = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [])
            guard let page = pages.first else { throw DaymarkError("Missing project page.") }
            let markdown = try String(contentsOf: page, encoding: .utf8)
            try expect(markdown.contains(task.notes) && markdown.contains(done.title) && markdown.contains("../Notes/"),
                       "Return keeps the reviewed completed tasks, task notes and linked notes")
        }
    }
}
#endif
