#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func returnWindowChecks(in output: URL? = nil) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible Return windows fixture.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Returns.sqlite"))
        let local = Workspace(database: db)
        let alternate = try Database(url: db.url)
        let service = ReturnService(db)
        let long = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"

        let panel = SnapshotWindow(contentRect: .init(x: 0, y: 0, width: 234, height: 56),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.setFrameOrigin(NSPoint(x: -15400, y: -15400))
        defer { panel.orderOut(nil) }

        func host<V: View>(_ view: V, _ name: String, width: CGFloat, height: CGFloat) async throws {
            let content = view.environmentObject(local).foregroundStyle(.ink).tint(.brand)
                .environment(\.narrowPage, width < 674)
                .frame(width: width, height: height).background(.canvas)
            let root = NSHostingView(rootView: content)
            panel.setContentSize(.init(width: width, height: height))
            panel.contentView = root
            panel.orderBack(nil)
            root.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(850))
            try await capture(name)
        }

        func capture(_ name: String) async throws {
            guard let output else { return }
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0, let host = panel.contentView,
                  let pixels = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw DaymarkError("Cannot capture the hidden return window.")
            }
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: pixels)
            try pixels.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }

        func tap(_ x: CGFloat, _ top: CGFloat) async throws {
            try await click(panel, x: x, y: panel.frame.height - top)
        }

        var previous = Preferences()
        previous.order.removeAll { $0 == .returnWindows }
        previous.hiddenWidgets.remove(.returnWindows)
        try db.save(previous)
        local.reload()
        let item = BoardItem(.returnWindows)
        try expect(local.prefs.order.contains(.returnWindows) && !local.prefs.widgets.contains(.returnWindows),
                   "Adopt Return windows without changing an existing dashboard")
        try expect(local.prefs.sizes(item) == [.glance, .standard, .wide, .tall, .large], "All five return widget sizes")
        try expect(local.prefs.styles(item) == [.standard, .returnQueue], "Saved windows companion")
        for symbol in [ModuleID.returnWindows.symbol, DashboardStyle.returnQueue.symbol(for: .returnWindows)] {
            try expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "Return symbol " + symbol)
        }
        try await host(ReturnWidget(glance: true), "empty", width: 234, height: 56)
        try await tap(117, 28)
        try expect(local.location == Location(page: .returnWindows, section: .returnNew), "Empty Glance opens a blank pair")
        let empty = try alternate.all(WorkItem.self)
        try expect(empty.isEmpty, "Starting a pair creates no tasks")
        if output != nil {
            try await host(ReturnWidget(glance: true, queue: true), "empty-companion", width: 234, height: 56)
            try await tap(117, 28)
            try expect(local.location.section == .returnExample, "Companion Glance opens the editable example")
            try await host(ReturnWindowsPage(), "example", width: long ? 520 : 704, height: 580)
            try await key(panel, "\r", code: 36, flags: [])
            try await Task.sleep(for: .milliseconds(500))
            try await capture("example-options")
            let proposedTasks = try alternate.all(WorkItem.self)
            let proposedWindows = try alternate.all(ReturnWindow.self)
            try expect(proposedTasks.isEmpty && proposedWindows.isEmpty, "Searching from the keyboard keeps the example unsaved")
        }
        local.go(.dashboard)
        try ReturnFixture.install(local, long: long)
        let rows = local.returnRows
        guard let first = rows.first, rows.count == 3 else { throw DaymarkError("The three sample pairs are missing.") }
        try expect(Planner().minute(of: first.window.launch.start) == 555 &&
                   Planner().minute(of: first.window.check.start) == 675, "Quarter-hour pairing avoids the studio meeting")
        try await host(ReturnWidget(glance: true), "glance", width: 234, height: 56)
        try await tap(105, 28)
        try expect(local.selection == first.id, "Glance opens the next return by exact ID")
        if let output {
            var picked: WorkItem?
            let date = first.window.launch.start
            let picker = ReturnTaskPicker(day: date, nextDay: true, excluding: nil) { picked = $0 }
            try await host(picker, "task-picker", width: 494, height: 410)
            try await tap(88, 150)
            guard let meeting = picked, meeting.title == "Studio meeting" else {
                throw DaymarkError("Expected the open timed task in the visit picker.")
            }
            let combined = ReturnRequest(launch: .existing(meeting),
                                         check: .create(id: UUID(), title: "Follow up", minutes: 15), day: date)
            let reuse = try service.options(combined, context: local.returnContext(on: date))
            try expect(reuse.launchOrigin == .fixed && reuse.recommended?.launch.duration == 45 &&
                       reuse.recommended?.launch.start == Planner().date(on: date, minute: 630),
                       "Using a timed task keeps the selected booking and duration")
            try await host(ReturnWidget(glance: true, queue: true), "queue-glance", width: 234, height: 56)
            try await tap(102, 25)
            try expect(local.page == .returnWindows && local.selection == nil, "Glance total opens the full list")
            for width: CGFloat in [234, 530] {
                local.go(.dashboard)
                try await host(ReturnWidget(), "next-\(Int(width))", width: width, height: 200)
                try await tap(width / 2, 62)
                try expect(local.selection == first.id, "The elapsed diagram opens the selected pair")
                local.go(.dashboard)
                try await tap(width - 40, 113)
                try expect(local.selection == first.id, "Latest start opens its own visit")
                try await tap(68, 175)
                if case .task(let chosen, let isNew, _) = local.modal {
                    try expect(chosen.id == first.window.check.id && !isNew, "The return task opens the original record")
                } else { throw DaymarkError("The task action did not open the return task.") }
                local.go(.dashboard)
                try await host(ReturnWidget(queue: true), "queue-\(Int(width))", width: width, height: 200)
                for (index, top) in [54.0, 104.0, 156.0].enumerated() {
                    try await tap(65, top)
                    try expect(local.selection == rows[index].id, "Queue row \(index + 1) opens its own pair")
                }
                try await tap(64, 9)
                try expect(local.page == .returnWindows && local.selection == nil, "All windows opens the complete list")
            }
            for (size, width) in [(WidgetSize.tall, CGFloat(234)), (.large, CGFloat(530))] {
                try await host(WidgetBody(item: item, style: .standard, size: size), "size-\(Int(width))",
                               width: width, height: size.bodyHeight)
                try await tap(width / 2, 62)
                try expect(local.selection == first.id, "Paired view opens its primary visit")
                try await tap(68, 391)
                try expect(local.selection == rows[1].id, "Paired view opens its companion visit")
            }
            try await host(ReturnDetail(row: first), "detail", width: 954, height: 900)
            try await tap(870, 740)
            guard case .fit(let openingDay, _, let ending) = local.modal else {
                throw DaymarkError("Expected What fits? for this opening.")
            }
            try expect(Calendar.current.isDate(openingDay, inSameDayAs: first.window.launch.start) && ending == 630,
                       "What fits selects the specific gap before the meeting")
            var filler = WorkItem(title: "Review the caption")
            filler.duration = 15
            try db.storeTask(filler)
            local.reload()
            try await host(TaskFitSheet(day: openingDay, endingAt: ending), "opening", width: 576, height: 372)
            try await tap(513, 254)
            let reserved = try alternate.get(WorkItem.self, id: filler.id)
            try expect(reserved?.minute == 570 && reserved?.day == openingDay,
                       "An ordinary task uses 09:30 inside the pair even when 09:00 is free")
            local.undoNotice()
            let undone = try alternate.get(WorkItem.self, id: filler.id)
            let preservedVisits = try alternate.get(ReturnWindow.self, id: first.id)
            try expect(undone?.minute == nil && preservedVisits == first.window,
                       "Undoing the filler keeps both linked visits")
            local.modal = nil
            let day = Planner().addingDays(28, to: local.now)
            let request = ReturnFixture.request(day: day, long: long)
            let context = local.returnContext(on: day)
            let options = try service.options(request, context: context)
            guard let option = options.recommended else { throw DaymarkError("The test has no return option.") }
            try await host(ReturnChoices(options: options, edit: {}), "choices", width: long ? 510 : 750, height: 728)
            if !long {
                try await tap(670, 376)
                try await capture("flexible")
                try expect(local.returnRows.count == 3, "Comparing allowances keeps the schedule unchanged")
            }
            let review = try service.review(request, pair: option, context: context)
            let baseline = local.tasks.count
            try await host(ReturnApproval(review: review), "review", width: 498, height: 412)
            if long { try await key(panel, "\r", code: 36, flags: []) }
            else { try await tap(409, 380) }
            try expect(local.tasks.count == baseline + 2 && local.returnRows.count == 4, "Approving reserves both visits")
            let newID = local.selection
            let saved = try alternate.all(ReturnWindow.self)
            try expect(saved.count == 4 && saved.contains { $0.id == newID }, "Second connection sees the complete pair")
            local.undoNotice()
            try expect(local.tasks.count == baseline && local.returnRows.count == 3, "Undo removes the untouched new pair")
            let stale = try service.review(request, pair: option, context: context)
            try await host(ReturnApproval(review: stale), "stale", width: 498, height: 412)
            var blocker = WorkItem(title: "Other client")
            blocker.day = day
            blocker.minute = 555
            blocker.duration = 15
            try alternate.storeTask(blocker)
            try await key(panel, "\r", code: 36, flags: [])
            try await capture("blocked")
            let held = try alternate.all(ReturnWindow.self)
            try expect(held.count == 3 && local.tasks.count == baseline + 1, "An intervening booking prevents both writes")
            try expect(FileManager.default.fileExists(atPath: output.appendingPathComponent("blocked.png").path),
                       "Captured the stale approval in a hidden window")
            let instant = first.window.scheduledReady.addingTimeInterval(-15 * 60)
            let observation = try service.ready(first.window, now: instant)
            local.now = instant
            local.reload()
            guard let marked = local.returnRows.first(where: { $0.id == first.id }),
                  let launch = marked.launch, let check = marked.check else {
                throw DaymarkError("Missing observed return.")
            }
            try expect(marked.phase == .late, "An early finish can make the return late")
            try await host(ReturnDetail(row: marked), "early", width: 664, height: 790)
            let updated = ReturnRequest(launch: .existing(launch), check: .existing(check),
                                        day: first.window.launch.start, replacing: marked.window)
            let availability = local.returnContext(on: updated.day)
            let adjusted = try service.options(updated, context: availability, now: instant)
            guard let late = adjusted.rows.first?.late, adjusted.recommended == nil else {
                throw DaymarkError("Expected a missed window during the meeting.")
            }
            let lateReview = try service.review(updated, pair: late, context: availability, acceptLate: true, now: instant)
            try await host(ReturnApproval(review: lateReview), "late", width: 498, height: 412)
            try await key(panel, "\r", code: 36, flags: [])
            let preserved = try alternate.get(ReturnWindow.self, id: first.id)
            try expect(preserved == marked.window, "Return cannot confirm an unacknowledged late visit")
            try service.undo(observation)
            local.now = model.now
            local.reload()
        }
        local.go(.returnWindows, id: first.id)
        local.prefs.disabled.insert(.tasks)
        try expect(!local.returnAvailable && local.returnRows.isEmpty && local.prefs.styles(item) == [.standard],
                   "Disabling Tasks hides paired content")
        local.prefs.disabled.remove(.tasks)
        local.prefs.disabled.insert(.planner)
        try expect(!local.returnAvailable && local.returnRows.isEmpty, "Disabling Planner hides paired content")
        local.prefs.disabled.remove(.planner)
        local.prefs.disabled.insert(.returnWindows)
        try expect(local.page != .returnWindows && !local.prefs.available(item), "Disabling Return windows closes its page and widget")
        let restored = Workspace(database: try Database(url: db.url))
        try expect(!restored.enabled(.returnWindows) && restored.items(ReturnWindow.self).count == 3,
                   "Relaunch retains the disabled module and all pairs")
    }
}
#endif
