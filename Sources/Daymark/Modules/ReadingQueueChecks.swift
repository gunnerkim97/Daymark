#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

@MainActor
enum ReadingQueueDemo {
    @discardableResult static func install(_ model: Workspace, longTitles: Bool? = nil) throws -> [ReadingQueue.Entry] {
        guard model.isPreview else { throw DaymarkError("A reading demo needs a temporary preview window.") }
        let env = ProcessInfo.processInfo.environment
        let samples = try ReadingQueue.samples(at: model.now, longTitles: longTitles ?? (env["DAYMARK_LONG"] == "1"))
        let store = model.db
        for (job, run, note) in samples { try store.save(job); try store.save(run); try store.save(note) }
        let service = ReadingQueueService(database: store)
        let initial = try ReadingQueue(database: store).filtered()
        guard initial.count >= 6 else { throw DaymarkError("The reading list sample is incomplete.") }
        try service.mark(initial[1], read: true)
        _ = try service.save(ReadingQueueService.preview(initial[3].item))
        if try store.all(ResearchQuestion.self).isEmpty {
            try store.save(ResearchQuestion(title: "Which paper gives the most accurate proof?"))
        }
        model.reload()
        return try ReadingQueue(database: store).filtered()
    }
}

extension InteractionChecks {
    func readingQueueChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a temporary preview window.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try Database(url: directory.appendingPathComponent("reading.sqlite"))
        let workspace = Workspace(database: database)
        let fixtures = try ReadingQueueDemo.install(workspace, longTitles: false)
        let first = fixtures[0]
        let other = try Database(url: database.url)
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let root = NSHostingView(rootView: view.environmentObject(workspace)
                .environment(\.openURL, OpenURLAction { _ in .discarded })
                .foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = workspace
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -13900, y: -13900))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(480))
            return panel
        }
        let widget = try await host(RoutinesWidget().frame(width: 234, height: 200))
        defer { widget.orderOut(nil) }
        try await click(widget, x: 198, y: 14)
        try expect(workspace.page == .routines && workspace.location.section == .readingQueue,
                   "Reading widget opens the queue from its narrowest card")
        widget.orderOut(nil)

        let list = try await host(RoutinesPage().frame(width: 952, height: 760))
        defer { list.orderOut(nil) }
        try await key(list, "u", code: 32, flags: [.command, .option])
        try expect(try ReadingQueue(database: other).entry(first.id)?.isRead == true,
                   "Reading shortcut marks the first headline and survives reopen")
        try await key(list, "u", code: 32, flags: [.command, .option])
        try expect(try ReadingQueue(database: other).entry(first.id)?.isRead == false,
                   "Repeating the shortcut uses the new read state")
        try await click(list, x: 574, y: list.frame.height - 395)
        guard case let .task(task, isNew, _) = workspace.modal else { throw DaymarkError("Missing task draft for the selected headline") }
        try expect(try other.all(WorkItem.self).isEmpty && isNew && task.title.contains(first.item.title) &&
                   task.notes.contains(first.item.article.website?.absoluteString ?? "missing"),
                   "Reading opens a task draft with its web address and leaves Tasks unchanged")
        workspace.modal = nil
        list.orderOut(nil)

        let narrow = try await host(RoutinesPage().frame(width: 520, height: 610))
        defer { narrow.orderOut(nil) }
        try await click(narrow, x: 118, y: narrow.frame.height - 173)
        try await key(narrow, "u", code: 32, flags: [.command, .option])
        try expect(try ReadingQueue(database: other).entry(first.id)?.isRead == true,
                   "Narrow reading list opens the chosen article before the shortcut")
        try await key(narrow, "z", code: 6, flags: .command)
        try expect(try ReadingQueue(database: other).entry(first.id)?.isRead == false,
                   "Undo restores the same article in a compact reader")
        narrow.orderOut(nil)

        let review = try ReadingQueueService.Review(fixtures.filter { !$0.isRead })
        let bulk = try await host(ReadingQueueReview(review))
        defer { bulk.orderOut(nil) }
        try await click(bulk, x: 46, y: bulk.frame.height - 149)
        try await key(bulk, "s", code: 1, flags: .command)
        try expect(try ReadingQueue(database: other).filtered(.unread).map(\.id) == [first.id],
                   "Review honors a deselected headline when saved with Command-S")
        try await key(bulk, "z", code: 6, flags: .command)
        try expect(try ReadingQueue(database: other).filtered(.unread).map(\.id) == review.entries.map(\.id),
                   "Undo restores only the reviewed read states")
        bulk.orderOut(nil)

        let source = try await host(ReadingQueueSave(item: first.item))
        defer { source.orderOut(nil) }
        workspace.prefs.disabled.insert(.library)
        try await key(source, "s", code: 1, flags: .command)
        try expect(try ReadingQueue(database: other).entry(first.id)?.item.isSaved == false,
                   "Disabling Library prevents a source save from an open review")
        workspace.prefs.disabled.remove(.library)
        try await Task.sleep(for: .milliseconds(250))
        try await key(source, "s", code: 1, flags: .command)
        let saved = try other.all(Note.self).first { $0.readingItemID == first.id }
        try expect(saved?.sourceURL == first.item.article.website?.absoluteString && saved?.links == [first.item.digestID],
                   "Saved reading source retains original URL and digest link")
        try await key(source, "z", code: 6, flags: .command)
        try expect(try ReadingQueue(database: other).entry(first.id)?.item.isSaved == false,
                   "Undo removes an unedited reading source")
    }
}
#endif
