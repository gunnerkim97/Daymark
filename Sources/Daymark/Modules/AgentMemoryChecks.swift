#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    /// Simulated consent and submission stop at a recording closure. No CLI
    /// process, provider, key, clipboard, live workspace or visible window.
    func agentMemoryChecks() async throws {
        guard model.isPreview, NSApp.activationPolicy() == .accessory,
              let path = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"] else {
            throw DaymarkError("Session checks require a private fixture.")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appendingPathComponent("session.sqlite"))
        let local = Workspace(database: database)
        let dark = ProcessInfo.processInfo.environment["DAYMARK_DARK"] == "1"
        let long = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let service = AgentService(database: database)
        let memory = MemoryService(database: database)
        let title = long ? "겨울 전시회를 위한 사진과 인터뷰 원고 최종 확인 및 보도 자료 정리" : "Winter exhibition"
        let project = Project(name: title)
        var work = WorkItem(title: long ? "최종 인쇄 교정지에 사진 제목과 촬영 장소를 기재하고 확인하기" : "Check the cover proof")
        work.projectID = project.id
        try database.save(project)
        try database.save(work)
        let profile = try service.saveProfile(.init(name: long ? "작업용 자료 검토와 번역을 위한 개인 연결" : "Editorial review",
                                                    provider: .geminiCLI, model: "gemini-4-neon"))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.autoBrief = true
        policy.allowTools = true
        policy.offerConsolidation = true
        policy.embedding = .init(provider: .off)
        policy.providers = Set(MemoryProvider.allCases)
        try memory.configure(policy)
        try memory.add(MemoryEntry(subject: "Editorial team", predicate: "chose", object: "uncoated paper", category: .decision,
                                   details: "The uncoated stock kept the shadow detail without glare.", projectID: project.id))
        try memory.add(MemoryEntry(subject: "Earlier proof", predicate: "failed because", object: "the spine was too narrow",
                                   category: .negative, projectID: project.id))
        let request = AgentRequest(prompt: "Review the cover proof. Which issues should I check before printing?",
                                   profileID: profile.id, taskID: work.id)
        local.reload()
        func show<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand)
                .background(.canvas).environment(\.colorScheme, dark ? .dark : .light))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.alphaValue = 0
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -12_000, y: -12_000))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(390))
            panel.setContentSize(host.fittingSize)
            try await Task.sleep(for: .milliseconds(180))
            return panel
        }
        func capture(_ panel: SnapshotWindow, _ name: String) throws {
            guard let view = panel.contentView, panel.alphaValue == 0,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw DaymarkError("Missing session fixture surface.")
            }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let file = URL(fileURLWithPath: path).appendingPathComponent("agent-memory-\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: file)
        }
        guard let options = try service.memoryOptions(profileID: profile.id, taskID: work.id) else {
            throw DaymarkError("No project briefing options.")
        }
        var approved = false
        let consent = try await show(AgentMemoryConsent(options: options) { approved = true })
        defer { consent.orderOut(nil) }
        try capture(consent, "consent")
        try await click(consent, x: 380, y: 32)
        try expect(approved, "A click grants this project and connection access")
        let reopened = try Database(url: database.url)
        guard let saved = try AgentService(database: reopened).memoryOptions(profileID: profile.id, taskID: work.id) else {
            throw DaymarkError("The project grant was unavailable after reopening.")
        }
        try expect(saved.approved, "A project briefing grant survives reopening the workspace")
        let composer = try await show(AgentComposer(draft: request, offersBriefing: true))
        defer { composer.orderOut(nil) }
        try capture(composer, "composer")
        var approvedRequest: AgentRequestReview?
        let preview = try await show(AgentSessionPreview(draft: request, options: saved) { approvedRequest = $0 })
        defer { preview.orderOut(nil) }
        try capture(preview, "evidence")
        try await key(preview, "\r", code: 36, flags: [.command])
        try expect(approvedRequest?.message.contains("uncoated paper") == true &&
                   approvedRequest?.memory?.receipt.project == project.id, "Command-Return approves the displayed project evidence")
        let before = approvedRequest?.memory?.receipt.estimatedTokens ?? 0
        try await click(preview, x: 456, y: 546 - 229)
        try capture(preview, "narrowed")
        try await key(preview, "\r", code: 36, flags: [.command])
        try expect(approvedRequest?.memory?.facts.count == 1 &&
                   (approvedRequest?.memory?.receipt.estimatedTokens ?? before) < before,
                   "Removing one excerpt reduces the approved briefing")
        try await click(preview, x: 174, y: 546 - 183)
        try capture(preview, "message")
        try expect(try database.all(AgentRun.self).isEmpty && memory.receipts().isEmpty,
                   "A local briefing preview sends nothing and stores no run or receipt")
        var run = AgentRun(title: work.title, agent: profile.name, provider: profile.provider,
                           model: profile.model, request: request)
        run.status = .completed
        run.finishedAt = Date()
        run.output = "Cover uses uncoated stock.\nProofreader prefers a wider spine."
        run.summary = "Review the spine width."
        try database.save(run)
        policy = try MemoryPolicy.current(database).allow(database.memoryPermission(for: .init(run)))
        try memory.configure(policy)
        local.reload()
        guard let outcome = try service.handoffReview(run.id), !outcome.passages.isEmpty else {
            throw DaymarkError("Missing approved session evidence.")
        }
        let editor = try await show(AgentHandoffEditor(review: outcome))
        defer { editor.orderOut(nil) }
        try capture(editor, "handoff")
        try await click(editor, x: 128, y: 546 - 322)
        func field(_ view: NSView?) -> NSTextView? {
            if let text = view as? NSTextView, text.isEditable, text.string.isEmpty { return text }
            return view?.subviews.compactMap(field).first
        }
        guard let input = field(editor.contentView) else { throw DaymarkError("Missing editable outcome.") }
        input.insertText("A cover proof", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(230))
        try capture(editor, "proposal")
        try await key(editor, "\r", code: 36, flags: [.command])
        let proposals = try memory.timeline(project: project.id).filter { $0.object.name == "A cover proof" }
        try expect(proposals.count == 1 && proposals.first?.trust == .proposal,
                   "Saving a typed handoff creates one unconfirmed proposal")
        let page = try await show(AgentDetail(run: run, back: {}, retry: { _ in }).frame(width: long ? 380 : 830, height: 610).padding(15))
        defer { page.orderOut(nil) }
        try capture(page, "detail")
    }
}
#endif
