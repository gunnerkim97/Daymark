#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryExtractionChecks(in folder: URL) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow,
              window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0,
              ProcessInfo.processInfo.environment["DAYMARK_EMPTY"] == "1",
              model.db.url.lastPathComponent == "Preview.sqlite",
              UUID(uuidString: model.db.url.deletingLastPathComponent().lastPathComponent) != nil,
              model.items(AgentProfile.self).isEmpty else { throw DaymarkError("Wrong extraction fixture") }
        let server = try MemoryExtractionLoopback()
        defer { server.stop() }
        let endpoint = try await server.start()
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library, .statements]
        policy.embedding = .init(provider: .off)
        let memory = MemoryService(database: model.db)
        try memory.configure(policy)
        let connection = AgentProfile(name: "Studio Mac", provider: .llamaCpp, model: "sample-reader",
                                       endpoint: endpoint)
        try model.db.save(connection)
        try memory.add(.init(subject: "Harbor exhibit", predicate: "has_owner", object: "Alex", category: .decision))
        let note = Note(title: "Harbor Museum planning meeting", body: """
        After the handover, Mira will now lead the Harbor exhibit. Signage design is due on Friday.
        팀에서 전시장 입구의 안내 표지판을 옮기기로 했다.
        The revised display schedule still needs a location for the winter reading event.
        PRIVATE_UNSELECTED
        """)
        try model.db.save(note)
        for number in 1...5 {
            try model.db.save(Note(title: ["Exhibition timeline", "Floor plan", "Labels and typography", "Visitor interviews", "Volunteer rota"][number-1],
                     body: (number == 5 ? "An earlier Harbor exhibit volunteer list includes KITE.\n" : "") +
                        (number == 1 ? "Harbor exhibit uses the old site map.\n" : "") +
                        String(repeating: "One short paragraph.\n", count: number * number * 2)))
        }
        model.reload()
        guard let fact = try memory.timeline().first(where: { $0.evidence.first?.source.id == note.id && $0.evidence.first?.location == "body line 1" }) else {
            throw DaymarkError("No fixture claim")
        }
        let flow = MemoryExtractionFlow()
        var saved = false
        let root = MemoryExtractionContent(fact: fact, flow: flow, didSave: { saved = true })
            .environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas)
        let host = NSHostingView(rootView: root)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: 514, height: 456)),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }

        func pause() async throws {
            try await Task.sleep(for: .milliseconds(230))
            for _ in 0..<70 {
                if !flow.busy { return }
                try await Task.sleep(for: .milliseconds(90))
            }
            throw DaymarkError("Busy extraction fixture")
        }

        func snapshot(_ name: String) async throws {
            try await pause()
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DaymarkError("Unable to capture sheet") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
            print("Snapshot \(name), \(host.bounds), \(flow.stage.title), \(flow.problem ?? "ok")")
            fflush(stdout)
        }

        try await snapshot("passages")
        try expect(flow.page?.passages.count == 4, "Load just the four original text passages")
        try await click(panel, x: 313, y: 381)
        try await snapshot("related")
        try expect(flow.related.count == 2 && flow.selected.isEmpty, "Show related sources only after local request")
        try await click(panel, x: 41, y: 310)
        try await pause()
        try expect(flow.selected.count == 1, "Select a related passage")
        try await click(panel, x: 435, y: 25)
        try await pause()
        try expect(flow.onlySelected, "Review selected leads")
        try await click(panel, x: 42, y: 320)
        try await pause()
        try expect(flow.selected.isEmpty && !flow.onlySelected, "Deselect a lead before sending")
        try await click(panel, x: 435, y: 381)
        try await snapshot("sources")
        try expect(flow.sources.count == 6, "Show the six authorized sources")
        try await click(panel, x: 122, y: 220)
        try await pause()
        try await click(panel, x: 42, y: 280)
        try await click(panel, x: 42, y: 206)
        try expect(flow.selected.count == 2, "Select exactly two evidence rows by click")
        try await click(panel, x: 64, y: 70)
        try await snapshot("selections")
        try expect(flow.onlySelected, "Inspect only selected passages")
        try await click(panel, x: 64, y: 70)
        try expect(!flow.onlySelected, "Return to the source")
        flow.profileID = connection.id
        try await snapshot("selected")
        try await click(panel, x: 436, y: 25)
        try await snapshot("preview")
        try await click(panel, x: 135, y: 176)
        try await snapshot("included")
        try await click(panel, x: 215, y: 176)
        try await snapshot("api")
        try await click(panel, x: 55, y: 176)
        guard let preview = flow.request else { throw DaymarkError("Missing request") }
        // The actual Send button remains disabled for every preview. Exercise
        // its operation only against the socket created by this check.
        try server.allow(preview)
        try expect(preview.profile == connection && !preview.profile.hasKey && !flow.approved, "The preview needs explicit consent")
        flow.send()
        try expect(flow.stage == .preview, "No send without one-time approval")
        try await click(panel, x: 27, y: 25)
        try expect(flow.approved, "Check the one-request consent box")
        flow.send()
        try await snapshot("suggestions")
        try expect(server.connections == 1 && server.matched, "Send the exact preview bytes once to the private fixture")
        guard let review = flow.review else { throw DaymarkError("No reviewed reply") }
        try expect(review.rows.count == 2 && review.reply.discarded == 1, "Discard a fabricated quote")
        try expect(review.rows[0].conflicts.first?.object.name == "Alex" && flow.kept.isEmpty, "Identify a possible conflict without choosing a side")
        try await click(panel, x: 36, y: 109)
        try await snapshot("compare")
        try await click(panel, x: 36, y: 109)
        try await click(panel, x: 351, y: 431)
        try await snapshot("second")
        try expect(flow.position == 1, "Next suggestion by click")
        try await click(panel, x: 454, y: 320)
        try expect(flow.stage == .edit, "Edit the second result")
        try await snapshot("edit")
        flow.edit?.predicate = .hasOwner
        try await click(panel, x: 301, y: 209)
        try expect(flow.edit?.object == "전시장", "Swap subject and object")
        try await click(panel, x: 302, y: 209)
        try await click(panel, x: 443, y: 25)
        try await pause()
        try expect(flow.review?.rows.last?.suggestion.predicate == .hasOwner && flow.kept.isEmpty, "Check the edited relationship locally")
        try await key(panel, "[", code: 33, flags: [.command])
        try expect(flow.position == 0, "Previous suggestion by keyboard")
        try await click(panel, x: 40, y: 78)
        try expect(flow.kept == [review.rows[0].id], "Select a single result by click")
        try await snapshot("kept")
        try await click(panel, x: 441, y: 25)
        try await pause()
        try expect(saved, "Save only the checked proposal")
        let pending = try memory.timeline(filter: .pending).filter { $0.method == .model }
        try expect(pending.count == 1 && pending[0].object.name == "Mira", "The proposal appears as unverified in Memory")
        let runs = try model.db.all(AgentRun.self)
        try expect(runs.count == 1 && runs[0].usage.totalTokens == 860 && runs[0].output.isEmpty,
                   "Count fixture token usage and keep the source and reply out of run history")
        let reopened = MemoryService(database: try Database(url: model.db.url))
        let again = try reopened.timeline(filter: .pending).filter { $0.method == .model }
        try expect(again == pending, "Saved proposal survives a new connection")
        let transient = MemoryExtractionFlow()
        func settle() async throws {
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(60))
                if !transient.busy { return }
            }
            throw DaymarkError("Busy transient review")
        }
        transient.start(database: model.db.url, fact: fact)
        try await settle()
        guard let original = transient.page?.passages.first else { throw DaymarkError("Missing temporary original") }
        transient.toggle(original)
        let unselected = Note(title: "Last browsed source", body: "A separate account.")
        try model.db.save(unselected)
        transient.choose(.init(unselected), title: unselected.title)
        try await settle()
        transient.preview(connection)
        try await settle()
        try model.db.delete(Note.self, id: unselected.id)
        transient.changed()
        try await settle()
        try expect(transient.stage == .preview && transient.page == nil && transient.sourceTitle != unselected.title,
                   "Discard a hidden, unselected page when its source changes")
        transient.back()
        try await settle()
        try expect(transient.page?.passages.isEmpty == true && transient.selected == [original],
                   "Back keeps the selection without redisplaying deleted text")
        transient.preview(connection)
        try await settle()
        transient.approved = true
        try expect(transient.request != nil && transient.stage == .preview, "Reach a second approval without sending")
        try reopened.configure(MemoryPolicy.current(model.db).excluding(.init(note)))
        transient.changed()
        try await settle()
        try expect(transient.stage == .unavailable && transient.selected.isEmpty && transient.request == nil &&
                   transient.review == nil && !transient.approved, "Revocation clears the local preview, selection and consent")
        let invalidated = try reopened.timeline(filter: .pending).filter { $0.method == .model }
        try expect(invalidated.isEmpty, "Revocation removes the evidence from authorized results")
        try expect(server.connections == 1, "No request after revocation")
    }
}
#endif
