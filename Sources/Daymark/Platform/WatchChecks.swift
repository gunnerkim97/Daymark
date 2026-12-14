#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func watchChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Use an isolated Watchlist preview.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("watch.sqlite"))
        let local = Workspace(database: database)
        let work = WatchService(database: database)

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas)
            let root = NSHostingView(rootView: content)
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -14_800, y: -14_800))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(360))
            return panel
        }

        func record(_ panel: SnapshotWindow, _ name: String) throws {
            guard ProcessInfo.processInfo.environment["DAYMARK_WATCH_CHECKS"] == "1",
                  let path = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"],
                  let content = panel.contentView, panel.alphaValue == 0, panel.frame.maxX < 0 else { return }
            content.layoutSubtreeIfNeeded()
            guard let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw DaymarkError("Could not capture a Watchlist interaction.")
            }
            content.cacheDisplay(in: content.bounds, to: image)
            let uri = URL(fileURLWithPath: path).appendingPathComponent(name + ".png")
            try image.representation(using: .png, properties: [:])?.write(to: uri)
        }

        let board = BoardItem(.watchlist)
        let empty = try await host(WatchlistWidget(glance: true).frame(width: 234, height: 56))
        try await click(empty, x: 117, y: 28)
        try expect(local.page == .watchlist && local.location.section == .watchNew,
                   "Empty Watchlist Glance opens the source picker")
        empty.orderOut(nil)
        local.go(.dashboard)
        try WatchFixture.install(local, long: true)
        let shelf = WatchShelf(local)
        guard let first = shelf.pending.first, let follow = shelf.tasks.first,
              let version = first.entry.nextVersion, let source = first.entry.noteID else {
            throw DaymarkError("Expected a Watchlist note and task in the synthetic fixture.")
        }
        try expect(local.prefs.sizes(board) == [.glance, .standard, .wide, .tall, .large],
                   "Watchlist supports all five board sizes")
        try expect(shelf.sources.count == 3 && shelf.tasks.count == 1, "Watchlist uses saved records")
        for width in [234.0, 300, 530, 950] {
            let card = try await host(WatchlistWidget().frame(width: width, height: 200))
            try await click(card, x: width - 17, y: 180)
            try expect(local.location.section == .watchPending, "Watchlist pending count at \(Int(width)) pt")
            local.go(.dashboard)
            try await click(card, x: 112, y: 135)
            try expect(local.selection == first.id && local.location.section == .watchChange(version.id, 0),
                       "Watchlist row opens the first unreviewed change at \(Int(width)) pt")
            card.orderOut(nil)
            local.go(.dashboard)
            let tasks = try await host(WatchlistWidget(followUps: true).frame(width: width, height: 200))
            try await click(tasks, x: width - 14, y: 130)
            try expect(local.selection == follow.source.id && local.location.section == .watchChange(follow.version.id, follow.change),
                       "Watchlist task link restores its exact change at \(Int(width)) pt")
            try await click(tasks, x: 90, y: 130)
            try expect(local.page == .tasks && local.selection == follow.id, "Watchlist task title opens that task")
            tasks.orderOut(nil)
            local.go(.dashboard)
        }
        let glance = try await host(WatchlistWidget(glance: true, followUps: true).frame(width: 234, height: 56))
        try await click(glance, x: 125, y: 28)
        try expect(local.location.section == .watchTasks, "Watchlist follow-up Glance opens open tasks")
        glance.orderOut(nil)
        local.go(.dashboard)
        let large = try await host(WidgetBody(item: board, style: .standard, size: .large).frame(width: 530))
        try await click(large, x: 120, y: 130)
        try expect(local.page == .tasks && local.selection == follow.id, "Large Watchlist pairs changes with active follow-ups")
        large.orderOut(nil)

        local.openWatch(first.entry)
        let page = try await host(WatchlistPage().frame(width: 850, height: 660))
        // WatchReader opens its saved copies asynchronously. Dispatch each
        // shortcut once, only when its expected change is actually displayed.
        let expected = try work.open(first.entry, version: version.id)
        func waitForChange(_ index: Int) async throws {
            guard expected.changes.indices.contains(index),
                  let text = expected.text(expected.changes[index], earlier: false), !text.isEmpty else {
                throw DaymarkError("Missing replacement line in the Watchlist fixture.")
            }
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(10))
            while !renderedLabels(page).contains(text) {
                guard clock.now < deadline else {
                    throw DaymarkError("Watchlist did not present change \(index + 1) of \(version.count).")
                }
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        try await waitForChange(0)
        try await key(page, "\u{f703}", code: 124, flags: [.command, .option])
        try expect(local.location.section == .watchChange(version.id, 1), "Next change keyboard command")
        try await waitForChange(1)
        try await key(page, "\u{f702}", code: 123, flags: [.command, .option])
        try expect(local.location.section == .watchChange(version.id, 0), "Previous change keyboard command")
        try await waitForChange(0)
        try await key(page, "\r", code: 36, flags: .command)
        try await waitForChange(2)
        let updated = try work.database.get(WatchEntry.self, id: first.id)
        try expect(updated?.pending == first.entry.pending - 1 && local.location.section == .watchChange(version.id, 2),
                   "Review skips previously reviewed work")
        page.orderOut(nil)

        guard let updated, var note = try database.get(Note.self, id: source) else {
            throw DaymarkError("The active Watchlist fixture changed.")
        }
        let opened = try work.open(updated)
        let links = try work.references(opened)
        guard let citation = links.items.first(where: { $0.evidence == .absent }),
              let choice = links.items.first(where: { $0.destination == .decision }) else {
            throw DaymarkError("Watchlist did not distinguish quoted and whole-source evidence.")
        }
        let connections = try await host(WatchConnections(session: opened, links: links, index: 0,
                                                           show: { _ in }).frame(width: 850))
        try await click(connections, x: 140, y: connections.frame.height - 62)
        try expect(local.page == .research && local.selection == citation.target, "Changed quote opens its exact research question")
        try expect(citation.referenceID.map(PageSection.researchHighlight) == local.location.section,
                   "The exact highlight identity survives the trip to Research")
        connections.orderOut(nil)
        local.followWatch(choice)
        try expect(local.page == .library && local.selection == choice.target && local.location.section == .decisionLog,
                   "Watchlist decision opens its exact record")
        local.prefs.disabled.insert(.tasks)
        try expect(local.prefs.styles(board) == [.standard] && WatchShelf(local).tasks.isEmpty,
                   "Disabled Tasks withdraws the Watchlist companion")
        local.prefs.disabled.remove(.tasks)
        local.prefs.disabled.insert(.library)
        try expect(WatchShelf(local).sources.allSatisfy(\.file), "Disabled Library conceals note copies")
        local.prefs.disabled.remove(.library)
        let another = try Database(url: database.url)
        note.body += "\nAn external edit"
        try another.save(note)
        var rejected = false
        do { _ = try work.review(opened, change: 2, reviewed: true, task: .init(title: "Stale task")) }
        catch { rejected = true }
        local.reload()
        try expect(rejected && !local.tasks.contains { $0.title == "Stale task" },
                   "A second connection cannot turn stale Watchlist text into work")
        let stale = try work.open(updated)
        try expect(stale.drifted, "The saved version remains readable after an external edit")
        local.openWatch(updated)
        let preview = try await host(WatchCaptureSheet(entry: updated))
        let undecided = try database.get(WatchEntry.self, id: first.id)
        try expect(undecided == updated, "Opening Watchlist preview saves nothing")
        try await key(preview, "\r", code: 36, flags: [])
        preview.orderOut(nil)
        guard let accepted = try database.get(WatchEntry.self, id: first.id),
              let current = accepted.versions.last else { throw DaymarkError("Missing saved preview.") }
        try expect(accepted.versions.count == updated.versions.count + 1 && current.pending > 0,
                   "Return saves a fresh Library snapshot")
        let acceptedView = try work.open(accepted, version: current.id)
        guard let index = acceptedView.changes.firstIndex(where: { $0.kind == .added }) else {
            throw DaymarkError("Missing the newly added line.")
        }
        let form = try await host(WatchTaskSheet(session: acceptedView, index: index))
        let total = local.tasks.count
        try await click(form, x: 423, y: form.frame.height - 70)
        try expect(local.tasks.count == total, "Use as title only changes a draft")
        try record(form, "watchDraftReady")
        try await key(form, "\r", code: 36, flags: [])
        form.orderOut(nil)
        guard let committed = try database.get(WatchEntry.self, id: first.id),
              let fresh = committed.versions.last?.decisions[index], let taskID = fresh.taskID else {
            throw DaymarkError("The follow-up did not save with the review.")
        }
        try expect(fresh.reviewed && local.item(WorkItem.self, id: taskID)?.title == "An external edit",
                   "Confirming Watchlist work creates exactly the selected title")
        guard let baseline = shelf.sources.first(where: { $0.entry.versions.count == 1 })?.entry else {
            throw DaymarkError("Missing Watchlist baseline.")
        }
        let pinned = try await host(WatchLinkSheet(entry: baseline))
        let priorTasks = local.tasks
        try await click(pinned, x: 427, y: pinned.frame.height - 78)
        try record(pinned, "watchLinePicker")
        try await click(pinned, x: 126, y: pinned.frame.height - 145)
        try record(pinned, "watchLineReady")
        try await click(pinned, x: 445, y: pinned.frame.height - 198)
        pinned.orderOut(nil)
        let savedLink = try database.get(WatchEntry.self, id: baseline.id)
        try expect(savedLink?.taskAnchors?.values.first?.number == 1 && local.tasks == priorTasks,
                   "A precise Watchlist line link preserves the original task")
        try another.save(MemoryPolicy().excluding(.init(note)))
        local.reload()
        try expect(!WatchShelf(local).sources.contains { $0.id == first.id }, "Explicit exclusions hide the source and its name")
        local.prefs.disabled.insert(.watchlist)
        local.go(.dashboard)
        local.openWatch(first.entry)
        try expect(local.page == .dashboard && !local.prefs.available(board), "Disabled Watchlist removes entry points")
        local.prefs.disabled.remove(.watchlist)
        let reopened = Workspace(database: try Database(url: database.url))
        let recovered = try work.database.get(WatchEntry.self, id: first.id)
        try expect(recovered == committed && WatchShelf(reopened).unavailable.contains(committed),
                   "Relaunch retains reviews and privacy choices")
    }
}
#endif
