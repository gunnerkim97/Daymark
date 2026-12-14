#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryPracticeChecks(in output: URL) async throws {
        guard model.isPreview, window is SnapshotWindow, NSApp.activationPolicy() == .accessory else {
            throw DaymarkError("Use an invisible preview workspace.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Untouched.sqlite"))
        let narrow = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let untouched = try db.all(MemoryEntry.self)
        let policy = try db.get(MemoryPolicy.self, id: MemoryPolicy.singleton)
        let local = Workspace(database: db), desk = MemoryDesk()
        let size = NSSize(width: 536, height: 485)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                   backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.isReleasedWhenClosed = false
        panel.workspace = local
        panel.setFrameOrigin(NSPoint(x: -14800, y: -14800))
        defer { panel.orderOut(nil) }
        func present<V: View>(_ view: V) async throws {
            let content = view.environmentObject(local).environmentObject(desk).environmentObject(local.memoryShelf)
                .foregroundStyle(.ink).tint(.brand).environment(\.narrowPage, narrow)
                .frame(width: size.width, height: size.height).background(.canvas)
            panel.contentView = NSHostingView(rootView: content)
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(640))
        }
        func tap(_ x: CGFloat, _ y: CGFloat) async throws {
            try await click(panel, x: x, y: size.height - y)
        }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(720))
            guard panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0, let host = panel.contentView,
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw DaymarkError("Missing offscreen preview frame.")
            }
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }
        var current: MemoryPractice?
        func waitFor(_ condition: (MemoryPractice) -> Bool) async throws {
            for _ in 0..<180 {
                if let current, condition(current) { return }
                try await Task.sleep(for: .milliseconds(110))
            }
            throw DaymarkError("The expected example was not displayed.")
        }
        var practice = MemoryPracticeSheet()
        practice.observed = { current = $0 }
        try await present(practice)
        try await waitFor { !$0.options.korean }
        try await capture("trace")
        try expect(current?.path.count == 2 && current?.included == false, "Two links, no unapproved step")
        try await tap(28, 309)
        try await waitFor { !$0.options.includeCare && $0.path.isEmpty }
        try expect(current.map { !$0.next.context.contains($0.care) } == true, "Excluding the care note removes the path and glass")
        try await capture("exclude")
        try await tap(28, 309)
        try await waitFor { $0.options.includeCare && $0.path.count == 2 }
        try await tap(264, 84)
        try await capture("proposal")
        try await tap(144, 246)
        try await waitFor { $0.options.decision == .confirm && $0.included }
        try expect(current?.next.facts.contains { $0.method == .worker && $0.trust == .confirmed } == true, "The example worker suggestion enters the briefing after confirmation")
        try await capture("confirm")
        try await tap(418, 84)
        try await capture("brief")
        try await tap(131, 459)
        try await waitFor { $0.options.korean && $0.included }
        try expect(current?.next.context.contains("설치일") == true, "Switching language keeps the review choice")
        try await capture("korean")
        try await tap(266, 84)
        try await Task.sleep(for: .milliseconds(300))
        try await tap(211, 246)
        try await waitFor { $0.options.korean && $0.options.decision == .reject && !$0.included }
        try expect(current?.next.context.contains("설치일") == false, "Rejecting the Korean suggestion removes it")
        try expect(try policy?.revision == db.get(MemoryPolicy.self, id: MemoryPolicy.singleton)?.revision &&
                   untouched.count == db.all(MemoryEntry.self).count && db.all(MemoryHandoff.self).isEmpty,
                   "The exercise leaves workspace permissions, handoffs and entries alone")
        // Separate workspace. The exercise above must never see a private record.
        let privateDB = try Database(url: folder.appendingPathComponent("Approvals.sqlite"))
        let access = MemoryService(database: privateDB)
        var prefs = MemoryPolicy()
        prefs.enabled = true
        prefs.providers = [.sessions]
        prefs.embedding = .init(provider: .off)
        try access.configure(prefs)
        var run = AgentRun(title: "Compare the two paper stocks", agent: "Demo", provider: .llamaCpp)
        run.status = .completed
        run.prompt = run.title + " without losing the pencil lines."
        run.output = "Try an uncoated sheet.\nCompare the sample in daylight."
        run.summary = "Suggested an uncoated sheet"
        try privateDB.save(run)
        let owner = Workspace(database: privateDB)
        defer { panel.workspace = local }
        panel.workspace = owner
        let bigger = NSSize(width: 592, height: 690)
        panel.setContentSize(bigger)
        var requested: MemoryAccessChange?
        let picker = MemoryPrivatePicker(change: Binding(get: { requested }, set: { requested = $0 }))
            .environmentObject(owner).environmentObject(desk).foregroundStyle(.ink).tint(.brand)
            .padding(16).frame(width: bigger.width, height: bigger.height, alignment: .topLeading).background(.canvas)
        panel.contentView = NSHostingView(rootView: picker)
        panel.orderBack(nil)
        try await capture("choices")
        func choose(_ x: CGFloat, _ y: CGFloat) async throws {
            try await click(panel, x: x, y: bigger.height - y)
        }
        try await choose(440, 169)
        try await capture("private-preview")
        try expect(try requested == nil && MemoryPolicy.current(privateDB).approved.isEmpty && access.sources().isEmpty,
                   "Previewing a private run writes no approval or source")
        try await choose(482, 227)
        try await capture("private-more")
        try await choose(530, 173)
        try expect(requested?.detail.contains("prompt") == true &&
                   requested?.policy.approved.first?.source == .init(run),
                   "Allow requests a second decision about this run and mentions prompt text")
        try expect(try MemoryPolicy.current(privateDB).approved.isEmpty,
                   "Opening the confirmation still leaves the run private")
    }
}
#endif
