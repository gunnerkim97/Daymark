#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func memoryAnswerChecks(in folder: URL) async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory, window is SnapshotWindow,
              window.alphaValue == 0, window.frame.maxX < 0, window.frame.maxY < 0,
              ProcessInfo.processInfo.environment["DAYMARK_EMPTY"] == "1",
              model.db.url.lastPathComponent == "Preview.sqlite",
              UUID(uuidString: model.db.url.deletingLastPathComponent().lastPathComponent) != nil,
              model.items(AgentProfile.self).isEmpty else { throw DaymarkError("Wrong question fixture") }
        let server = try MemoryExtractionLoopback()
        defer { server.stop() }
        let endpoint = try await server.start()
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .off)
        let memory = MemoryService(database: model.db)
        try memory.configure(policy)
        let connection = AgentProfile(name: "Studio Mac", provider: .llamaCpp, model: "sample-reader", endpoint: endpoint)
        try model.db.save(connection)
        let sentence = "Min confirmed the new meeting room is the East Gallery."
        let note = Note(title: "Harbor Museum planning meeting", body: """
        \(sentence)
        Last winter the meeting was held in the West Wing.
        Spare signs are in the storage room.
        """)
        try model.db.save(note)
        try model.db.save(Note(title: "전시 준비 회의 및 안내 자료",
                               body: "The meeting agenda includes signage for the new permanent collection."))
        model.reload()
        let briefing = try await memory.retrieve(.init("East Gallery meeting room"))
        let sources = MemoryAnswer.sources(in: briefing)
        guard let first = sources.first(where: { $0.excerpt == sentence }) else {
            throw DaymarkError("Missing the expected quotation")
        }
        let flow = MemoryAnswerSession(question: "Where are we meeting?", sources: [first] + sources.filter { $0.id != first.id }, project: nil)
        var opened: MemoryFact?
        let root = MemoryAnswerSheet(session: flow) { opened = $0 }
            .environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas)
        let host = NSHostingView(rootView: root)
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: 526, height: 464)),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }

        func snapshot(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(260))
            for _ in 0..<100 {
                if !flow.busy { break }
                try await Task.sleep(for: .milliseconds(90))
            }
            guard !flow.busy else { throw DaymarkError("Question fixture timed out") }
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw DaymarkError("Unable to capture sheet") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
            print("Snapshot \(name) \(flow.stage) \(flow.problem ?? "ok")")
            fflush(stdout)
        }

        try await snapshot("question")
        try expect(flow.selected.isEmpty && flow.profileID == nil && server.connections == 0, "Nothing preselected or transmitted")
        try await click(panel, x: 40, y: 310)
        try expect(flow.selected == [first.id], "Check exactly one passage")
        flow.profileID = connection.id
        try await snapshot("selection")
        try await key(panel, "\r", code: 36, flags: [])
        try await snapshot("review")
        guard let preview = flow.request else { throw DaymarkError("Missing question preview") }
        try server.allow(preview)
        try expect(!flow.approved && preview.profile == connection && server.connections == 0, "Check the message and destination locally")
        flow.send()
        try expect(flow.stage == .review && !flow.busy, "No transmission without explicit approval")
        try await click(panel, x: 26, y: 24)
        try expect(flow.approved, "Approve one question")
        // Preview launches keep the real send control disabled. Invoke its
        // implementation only after verifying the private loopback endpoint.
        flow.send()
        try await snapshot("answer")
        try expect(server.connections == 1 && server.matched, "The API received exactly the reviewed body")
        try expect(flow.reply?.discarded == 1 && flow.reply?.points.count == 1, "Hide the invented time and retain the supported answer")
        try expect(flow.reply?.run.usage.totalTokens == 860, "Record only usage and status for the exchange")
        let runs = try model.db.all(AgentRun.self)
        try expect(runs.count == 1 && runs[0].prompt.isEmpty && runs[0].output.isEmpty, "Keep question and answer out of history")
        try await click(panel, x: 99, y: 266)
        try expect(opened?.id == first.fact.id, "Open the cited fact from the answer")
        try await click(panel, x: 382, y: 24)
        try await snapshot("again")
        try expect(flow.stage == .select && flow.reply == nil && !flow.approved, "Asking again discards prior consent")
        try model.db.delete(Note.self, id: note.id)
        model.reload()
        try await snapshot("withdrawn")
        try expect(flow.stage == .unavailable && flow.sources.isEmpty && flow.question.isEmpty, "A withdrawn source clears the sheet")
    }
}
#endif
