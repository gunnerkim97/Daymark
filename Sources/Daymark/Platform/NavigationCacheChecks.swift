#if DEBUG
import AppKit
import DaymarkCore

extension InteractionChecks {
    func navigationCacheChecks() throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview workspace") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("navigation.sqlite"))
        let writer = try Database(url: db.url)
        let local = Workspace(database: db)
        let day = Calendar.current.startOfDay(for: local.now)
        local.now = day.addingTimeInterval(3600)
        let next = Planner().addingDays(1, to: day)
        let project = Project(name: "Proofs")
        var planned = WorkItem(title: "Correction")
        planned.projectID = project.id
        planned.day = day
        planned.tags = ["print"]
        planned.steps = [Step(title: "원고 확인")]
        planned.duration = 25
        var due = WorkItem(title: "Collect pages")
        due.deadline = day
        due.priority = 3
        due.duration = 15
        var finished = WorkItem(title: "Send to printer")
        finished.day = day
        finished.completedAt = day
        var later = WorkItem(title: "Approve")
        later.day = next
        let anchor = Note(title: "Proofs")
        let link = Note(title: "Source", body: "[[Proofs]]")
        try db.transaction {
            try db.save(project)
            for task in [planned, due, finished, later] { try db.save(task) }
            try db.save(anchor)
            try db.save(link)
        }
        local.reload()
        let cache = local.taskList
        let today = cache.read(in: local, scope: .today)
        try expect(today.items.map(\.id) == [planned.id, due.id, finished.id] && today.remaining == 40,
                   "Today includes completed plans and open deadlines, with only open minutes")
        local.now.addTimeInterval(60)
        try expect(cache.read(in: local, scope: .today).items == today.items, "Same day retains the Today list")
        try expect(cache.read(in: local, scope: .all, sort: "Priority").items.first?.id == due.id &&
                   cache.read(in: local, scope: .all, sort: "Deadline").items.first?.id == due.id &&
                   cache.read(in: local, scope: .all).items.first?.id == planned.id, "Task order follows the selected sort")
        try expect(cache.read(in: local, scope: .inbox).items.map(\.id) == [due.id] &&
                   cache.read(in: local, scope: .upcoming).items.map(\.id) == [later.id] &&
                   cache.read(in: local, scope: .done).items.map(\.id) == [finished.id], "Inbox, Upcoming and Done stay distinct")
        try expect(cache.read(in: local, scope: nil).items == local.tasks &&
                   cache.read(in: local, scope: nil, tag: "print", search: "원고").items.map(\.id) == [planned.id] &&
                   cache.read(in: local, scope: .all, project: project.id).items.map(\.id) == [planned.id],
                   "Board keeps source order and shares checklist, tag and project filters")
        local.now = next
        try expect(cache.read(in: local, scope: .today).items.map(\.id) == [later.id] &&
                   Set(cache.read(in: local, scope: .overdue).items.map(\.id)) == [planned.id, due.id],
                   "Crossing local midnight advances Today and Overdue")
        var rule = TaskViewRule()
        rule.projectID = project.id
        try expect(cache.read(in: local, scope: .done, view: rule).items.map(\.id) == [planned.id],
                   "A saved view replaces the day tabs")
        try writer.delete(Project.self, id: project.id)
        local.reload()
        try expect(cache.read(in: local, scope: .done, view: rule).items.isEmpty, "Removed project invalidates its saved view")
        try expect(cache.tags(in: local) == ["print"] && local.libraryIndex.linkedCount(for: anchor.id) == 1,
                   "Initial task tags and written links are visible")
        planned.tags = ["review"]
        try writer.save(planned)
        local.reload()
        try expect(cache.tags(in: local) == ["review"] &&
                   cache.read(in: local, scope: .all, tag: "review").items.map(\.id) == [planned.id],
                   "External task edit refreshes the tag menu and filtered list")
        try writer.delete(Note.self, id: anchor.id)
        local.reload()
        try expect(local.libraryIndex.note(anchor.id) == nil && local.libraryIndex.unresolvedCount(for: link.id) == 1,
                   "External note deletion refreshes written links in the shared graph")
    }
}
#endif
