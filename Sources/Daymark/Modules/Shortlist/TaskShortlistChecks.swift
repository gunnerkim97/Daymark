#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func shortlistChecks(in folder: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Expected an isolated shortlist preview.")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("Shortlist.sqlite"))
        let writer = try Database(url: db.url)
        let project = Project(name: "Orchard field guide")
        try db.save(project)
        let today = Calendar.current.startOfDay(for: Date())
        var approved = WorkItem(title: "Approve the cover photo")
        approved.completedAt = Date()
        try db.storeTask(approved)
        var items = [WorkItem]()
        let titles = ["Proof the orchard map", "Write the cover caption", "Label the photos", "배나무 개화 시기 확인"]
        for (i, title) in titles.enumerated() {
            var task = WorkItem(title: title)
            task.projectID = project.id
            task.duration = [45, 25, 15, 35][i]
            task.deadline = Planner().addingDays(i + 1, to: today)
            if i == 1 { task.waitsFor = [approved.id]; task.day = today; task.minute = 930 }
            try db.storeTask(task)
            items.append(task)
        }
        var blocked = WorkItem(title: "Send the proofs")
        blocked.waitsFor = items.map(\.id)
        try db.storeTask(blocked)
        let local = Workspace(database: db)
        let before = try writer.all(WorkItem.self)
        let ids = items.map(\.id)
        var plan = try TaskShortlist(ids: ids, target: 2)
        try plan.prefer(ids[0], over: ids[2])
        try plan.prefer(ids[0], over: ids[3])
        try plan.prefer(ids[1], over: ids[2])
        guard let pair = plan.next, Set([pair.left, pair.right]) == [ids[1], ids[3]] else {
            throw DaymarkError("Expected a final choice between two open tasks.")
        }

        func capture(_ panel: SnapshotWindow, _ name: String) throws {
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0,
                  let content = panel.contentView else { throw DaymarkError("Expected a hidden shortlist.") }
            content.layoutSubtreeIfNeeded()
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw DaymarkError("Could not draw the shortlist.")
            }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw DaymarkError("Could not encode the shortlist preview.")
            }
            try png.write(to: folder.appendingPathComponent("shortlist-\(name).png"), options: .atomic)
        }

        var applied: Set<UUID>?
        let panel = try await stylePanel(TaskShortlistSheet(tasks: items, initial: plan) { applied = $0 }, in: local)
        defer { panel.orderOut(nil) }
        try capture(panel, "compare")
        try await key(panel, "1", code: 18, flags: [])
        try capture(panel, "ready")
        try await key(panel, "z", code: 6, flags: .command)
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(applied == nil, "Undo restores the unresolved place and prevents applying it")
        try await key(panel, "s", code: 1, flags: [])
        try await key(panel, "1", code: 18, flags: [])
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(applied == nil, "A skipped pair makes no implicit choice")
        try await key(panel, "s", code: 1, flags: [])
        try await key(panel, "2", code: 19, flags: [])
        try await key(panel, "\r", code: 36, flags: .command)
        try expect(applied == [ids[0], pair.right], "Resuming the pair selects exactly the confirmed task IDs")
        panel.orderOut(nil)

        applied = nil
        let subset: Set<UUID> = [ids[0], ids[1], approved.id, blocked.id]
        let setup = TaskShortlistSheet(tasks: items + [approved, blocked], selected: subset) { applied = $0 }
        let picker = try await stylePanel(setup, in: local)
        defer { picker.orderOut(nil) }
        try await key(picker, "\r", code: 36, flags: .command)
        try await key(picker, "1", code: 18, flags: [])
        try await key(picker, "\r", code: 36, flags: .command)
        try expect(applied == [ids[0]], "The chosen subset excludes completed and blocked tasks")
        try expect(try writer.all(WorkItem.self) == before, "Shortlist choices never rewrite the tasks")

        try plan.prefer(ids[1], over: ids[3])
        let ready = ShortlistReview(plan, tasks: items)
        try expect(try ready.selection(in: db, visible: items) == [ids[0], ids[1]], "A current shortlist can be used")
        try expect((try? ready.selection(in: db, visible: Array(items.prefix(3)))) == nil,
                   "Every original task must still match the filter")
        var changed = items[2]
        changed.duration += 10
        try writer.storeTask(changed)
        try expect((try? ready.selection(in: db, visible: items)) == nil, "An edit outside the selected two also matters")
        try writer.storeTask(items[2])
        _ = try writer.setCompleted(approved.id, done: false)
        try expect((try? ready.selection(in: db, visible: items)) == nil, "A reopened prerequisite blocks a stale shortlist")
        try writer.storeTask(approved)
        _ = try writer.setCompleted(ids[1], done: true)
        try expect((try? ready.selection(in: db, visible: items)) == nil, "A remote completion invalidates the shortlist")
        local.reload()
        try expect(!ready.current(in: local.dependencies), "The sheet detects changes as the workspace refreshes")
        try writer.storeTask(items[1])
        var preferences = try writer.all(Preferences.self, limit: 1).first ?? Preferences()
        preferences.disabled.insert(.tasks)
        try writer.save(preferences)
        try expect((try? ready.selection(in: db, visible: items)) == nil, "Disabled Tasks cannot receive a shortlist")
    }
}
#endif
