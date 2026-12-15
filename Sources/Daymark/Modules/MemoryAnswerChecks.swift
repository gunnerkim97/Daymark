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
        let reviewer = try MemoryExtractionLoopback()
        let secondServer = try MemoryExtractionLoopback()
        let secondReviewer = try MemoryExtractionLoopback()
        let emptyServer = try MemoryExtractionLoopback()
        let paraphraser = try MemoryExtractionLoopback()
        let paraphraseReviewer = try MemoryExtractionLoopback()
        defer {
            for endpoint in [server, reviewer, secondServer, secondReviewer, emptyServer, paraphraser, paraphraseReviewer] {
                endpoint.stop()
            }
        }
        func fixture(_ listener: MemoryExtractionLoopback, _ name: String, _ modelID: String) async throws -> AgentProfile {
            let connection = AgentProfile(name: name, provider: .llamaCpp, model: modelID, endpoint: try await listener.start())
            try model.db.save(connection)
            return connection
        }
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .off)
        let memory = MemoryService(database: model.db)
        try memory.configure(policy)
        let connection = try await fixture(server, "Studio Mac", "sample-reader")
        let checker = try await fixture(reviewer, "Reading room", "sample-checker")
        let otherReader = try await fixture(secondServer, "제2 전시실", "sample-reader")
        let otherChecker = try await fixture(secondReviewer, "연구실", "sample-checker")
        let emptyReader = try await fixture(emptyServer, "Archive", "sample-reader")
        let writer = try await fixture(paraphraser, "Desk", "sample-reader")
        let proofreader = try await fixture(paraphraseReviewer, "Proofreader", "sample-checker")
        let sentence = "Min confirmed the new meeting room is the East Gallery."
        let note = Note(title: "Harbor Museum planning meeting", body: """
        \(sentence)
        Last winter the meeting was held in the West Wing.
        Spare signs are in the storage room.
        """)
        try model.db.save(note)
        let conflicting = "Jo says the meeting room is the West Wing instead of the East Gallery."
        try model.db.save(Note(title: "변경된 전시장 회의실", body: conflicting))
        try model.db.save(Note(title: "전시 준비 회의 및 안내 자료",
                               body: "The meeting agenda includes signage for the new permanent collection."))
        model.reload()
        let briefing = try await memory.retrieve(.init("East Gallery meeting room"))
        let sources = MemoryAnswer.sources(in: briefing)
        guard let first = sources.first(where: { $0.excerpt == sentence }),
              let second = sources.first(where: { $0.excerpt == conflicting }) else {
            throw DaymarkError("Missing the expected quotation")
        }
        let flow = MemoryAnswerSession(question: "Where are we meeting?", sources: [first] + sources.filter { $0.id != first.id }, project: nil)
        var opened: MemoryFact?
        var refined = false
        let root = MemoryAnswerSheet(session: flow, refine: { refined = true }) { opened = $0 }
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
        try await click(panel, x: 40, y: 280)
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
        try await snapshot("draft")
        try expect(server.connections == 1 && server.matched, "The API received exactly the reviewed body")
        try expect(flow.stage == .draft && flow.reply == nil && flow.draft?.needsReview == true,
                   "Keep the unverified draft separate from a final answer")
        try expect(!renderedLabels(panel).contains("The new meeting room is the East Gallery."), "Unchecked prose stays collapsed")
        try expect(flow.draft?.discarded == 1 && flow.draft?.points.count == 1, "Remove the invented time from the draft")
        try expect(flow.draft?.run.usage.totalTokens == 860, "Record only usage and status for the exchange")
        try expect(flow.reviewerID == nil && reviewer.connections == 0 && !flow.approved, "No automatic evidence check")
        try await click(panel, x: 22, y: 225)
        try await snapshot("unchecked")
        try expect(renderedLabels(panel).contains("The new meeting room is the East Gallery.") && flow.reply == nil,
                   "Reveal the unchecked wording only in a deliberate preview")
        try await click(panel, x: 22, y: 225)
        flow.reviewerID = checker.id
        try await snapshot("reviewer")
        try await key(panel, "\r", code: 36, flags: [])
        try await snapshot("check")
        try expect(flow.request?.isReview == true && flow.request?.profile == checker, "Select a separate checker")
        flow.send()
        try expect(flow.stage == .review && !flow.busy && reviewer.connections == 0, "First approval cannot authorize a second request")
        try await click(panel, x: 26, y: 24)
        try expect(flow.approved, "Approve just the second request")
        try await click(panel, x: 30, y: 440)
        try await snapshot("back")
        try expect(flow.stage == .draft && !flow.approved && reviewer.connections == 0, "Going back keeps a draft and clears approval")
        try await key(panel, "\r", code: 36, flags: [])
        try await snapshot("check-again")
        guard let check = flow.request, check.isReview else { throw DaymarkError("Missing review preview") }
        try reviewer.allow(check)
        try await click(panel, x: 26, y: 24)
        try expect(flow.approved, "Approve the fresh check")
        flow.send()
        try await snapshot("answer")
        try expect(reviewer.connections == 1 && reviewer.matched, "The checker received exactly the second preview")
        try expect(flow.stage == .finished && flow.draft == nil && flow.reply?.reviewed == true, "Show only checked points as results")
        try expect(flow.reply?.discarded == 1 && flow.reply?.points.count == 1 && flow.reply?.points.first?.status == .verified,
                   "Retain the supported room and drop the invented time")
        let runs = try model.db.all(AgentRun.self)
        try expect(runs.count == 2 && runs.allSatisfy { $0.prompt.isEmpty && $0.output.isEmpty && $0.usage.totalTokens == 860 },
                   "Keep both exchanges out of transcripts and record usage separately")
        try await click(panel, x: 99, y: 235)
        try expect(opened?.id == first.fact.id, "Open the cited fact from the answer")
        try await click(panel, x: 80, y: 24)
        try expect(refined, "Return to search without sending a question")
        try await click(panel, x: 340, y: 24)
        try await snapshot("again")
        try expect(flow.stage == .select && flow.reply == nil && flow.draft == nil && !flow.approved && flow.reviewerID == nil,
                   "Asking again discards both prior approvals")

        flow.question = "몇 시에 시작하나요?"
        flow.profileID = emptyReader.id
        flow.preview(emptyReader)
        try await snapshot("missing-time")
        guard let noTime = flow.request, !noTime.isReview else { throw DaymarkError("Missing time preview") }
        try emptyServer.allow(noTime, question: .missing)
        flow.approved = true
        flow.send()
        try await snapshot("unknown")
        try expect(emptyServer.matched && flow.stage == .finished && flow.reply?.status == .unknown &&
                   flow.reply?.reviewed == false && flow.draft == nil && secondReviewer.connections == 0,
                   "Missing time yields no answer and requires no second request")
        flow.edit()
        try await snapshot("retry")
        func repeatCheck(_ scenario: MemoryExtractionLoopback.Question, name: String,
                         with reader: AgentProfile, on author: MemoryExtractionLoopback,
                         checkedBy critic: AgentProfile, on reviewer: MemoryExtractionLoopback) async throws {
            flow.profileID = reader.id
            flow.preview(reader)
            try await snapshot(name + "-preview")
            guard let request = flow.request, !request.isReview else { throw DaymarkError("Missing draft preview") }
            try author.allow(request, question: scenario)
            flow.approved = true
            flow.send()
            try await snapshot(name + "-draft")
            flow.reviewerID = critic.id
            flow.previewReview(critic)
            try await snapshot(name + "-check")
            guard let review = flow.request, review.isReview else { throw DaymarkError("Missing review preview") }
            try reviewer.allow(review, question: scenario)
            flow.approved = true
            flow.send()
            try await snapshot(name)
            try expect(author.matched && reviewer.matched, "Both approved requests matched for " + name)
        }

        flow.question = "Where are we meeting?"
        try await repeatCheck(.paraphrase, name: "inferred", with: writer, on: paraphraser,
                              checkedBy: proofreader, on: paraphraseReviewer)
        try expect(flow.reply?.status == .inferred && renderedLabels(panel).contains("The meeting is in the East Gallery."),
                   "Keep a supported paraphrase visible with its inference label")
        flow.edit()
        try await snapshot("refine")
        flow.question = "회의실이 어디인가요?"
        flow.toggle(second.id)
        try await repeatCheck(.dispute, name: "disputed", with: otherReader, on: secondServer,
                              checkedBy: otherChecker, on: secondReviewer)
        try expect(flow.reply?.status == .disputed &&
                   flow.reply?.points.first?.status == .disputed, "Conflicting evidence cannot become a settled answer")
        let labels = renderedLabels(panel)
        try expect(labels.contains(sentence) && labels.contains(conflicting) &&
                   !labels.contains("The new meeting room is the East Gallery."), "Show both original accounts before disputed wording")

        try model.db.delete(Note.self, id: note.id)
        model.reload()
        try await snapshot("withdrawn")
        try expect(flow.stage == .unavailable && flow.sources.isEmpty && flow.question.isEmpty && flow.reply == nil && flow.draft == nil, "A withdrawn source clears the sheet")
    }
}
#endif
