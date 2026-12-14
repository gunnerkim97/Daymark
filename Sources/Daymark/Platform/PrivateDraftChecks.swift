#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func privateDraftChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden draft fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("drafts.sqlite"))
        let local = Workspace(database: database)
        let draft = local.privateDraft
        func panel<V: View>(_ view: V, width: CGFloat = 900, height: CGFloat = 637) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(local)
                .environment(\.narrowPage, width < 700).foregroundStyle(.ink).tint(.brand)
                .frame(width: width, height: height).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = host
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(430))
            return panel
        }
        func editor(_ view: NSView?) -> NSTextView? {
            if let view = view as? NSTextView { return view }
            for child in view?.subviews ?? [] { if let found = editor(child) { return found } }
            return nil
        }
        let privatePage = try await panel(PrivateDraftPage())
        defer { privatePage.orderOut(nil) }
        guard let field = editor(privatePage.contentView) else { throw DaymarkError("Expected a native draft editor.") }
        let message = "Ask Yun about the final date."
        field.insertText(message, replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(250))
        try expect(draft.text == message && draft.active, "Entering a draft in the private editor keeps it in this window")
        try await key(privatePage, "\r", code: 36, flags: [.command])
        try expect(draft.stage == .marking, "Command Return starts local marking")
        guard let source = editor(privatePage.contentView) else { throw DaymarkError("Expected a selectable original.") }
        let yun = (message as NSString).range(of: "Yun")
        try expect(!source.isEditable && source.isSelectable, "Marking preserves the original")
        source.setSelectedRange(yun)
        try await Task.sleep(for: .milliseconds(250))
        try await key(privatePage, "m", code: 46, flags: [.control, .command])
        try expect(draft.document?.ranges == [yun], "Keyboard protection uses the selected characters")
        try await key(privatePage, "\r", code: 36, flags: [.command])
        try expect(draft.stage == .preview && draft.exchange?.message.contains("Yun") == false,
                   "Preview removes the selected detail from the complete outgoing request")
        draft.checkedMessage = true
        try await key(privatePage, "\r", code: 36, flags: [])
        try await key(privatePage, "\r", code: 36, flags: [.command])
        try expect(draft.stage == .preview, "Neither Return shortcut copies or sends a request")
        draft.proceed(in: local)
        try expect(draft.stage == .preview && draft.issue != nil, "Debug previews cannot use the clipboard or a model")
        draft.clear()
        try await Task.sleep(for: .milliseconds(400))
        try await click(privatePage, x: 804, y: 558)
        try expect(draft.example && draft.count == 4, "Try an example marks four synthetic details")
        try await key(privatePage, "\r", code: 36, flags: [.command])
        try expect(draft.stage == .preview && !draft.checkedMessage, "Every request starts unchecked")
        try await click(privatePage, x: 12, y: 15)
        try expect(draft.checkedMessage, "The complete request has its own review checkbox")
        try await click(privatePage, x: 817, y: 15)
        try expect(draft.stage == .review && draft.review?.changes.count == 3 && !draft.showValues && !draft.canCopy,
                   "An offline reply opens with the values hidden")
        try await click(privatePage, x: 873, y: 576)
        try expect(draft.showValues && !draft.canCopy, "Revealing local values alone never enables copying")
        try await click(privatePage, x: 13, y: 15)
        try expect(draft.canCopy, "The writer must check the restored wording")
        try await click(privatePage, x: 127, y: 576)
        try expect(draft.showChanges, "Changes opens choices between each pair of protected details")
        try await click(privatePage, x: 132, y: 315)
        try expect(!draft.canCopy && draft.kept == [3], "Changing one wording choice requires another review")
        let adjusted = draft.review?.combining(keepOriginal: draft.kept).map(\.text).joined() ?? ""
        try expect(adjusted.contains("by Friday") && adjusted.contains("Could you please request"),
                   "Keep the original deadline while retaining the new opening")
        try await click(privatePage, x: 826, y: 15)
        try expect(!draft.showChanges && !draft.canCopy, "Checking the full text returns to the revised message")
        draft.showValues = false
        privatePage.orderOut(nil)

        for width: CGFloat in [234, 300, 530, 950] {
            local.go(.dashboard)
            let widget = try await panel(PrivateDraftWidget(), width: width, height: 200)
            defer { widget.orderOut(nil) }
            try await click(widget, x: width / 2, y: 103)
            try expect(local.page == .drafts && draft.stage == .review && !draft.showValues,
                       "The \(width) point card reopens this window’s review without revealing values")
            widget.orderOut(nil)
        }
        let other = Workspace(database: try Database(url: database.url))
        try expect(!other.privateDraft.active && other.items(AgentRun.self).isEmpty,
                   "Reopening a database cannot recover the private original or the local example")
        local.prefs.hiddenWidgets.insert(.drafts)
        try expect(draft.active, "Hiding the widget preserves the unsaved draft")
        local.prefs.disabled.insert(.drafts)
        try expect(!draft.active && draft.text.isEmpty && draft.exchange == nil && draft.review == nil &&
                   draft.document == nil && draft.pasted.isEmpty && local.page == .dashboard,
                   "Disabling Private drafts discards its in-memory original and restoration values")
        local.go(.drafts)
        try expect(local.page == .dashboard, "Disabled Private drafts has no navigation entry point")
        local.prefs.disabled.remove(.drafts)
        try PrivateDraftFixture.install("draftSend", model: local, long: false)
        draft.checkedMessage = true
        local.prefs.disabled.insert(.agents)
        try expect(draft.stage == .marking && !draft.checkedMessage && draft.submission == nil && draft.count == 5,
                   "Disabling Agents clears the reviewed destination while preserving local marks")
        try PrivateDraftFixture.install("draftError", model: local, long: false)
        try expect(draft.stage == .paste && draft.review == nil && draft.issue != nil && !draft.canCopy,
                   "A broken response cannot be restored")
        draft.pasted = draft.exchange?.block ?? ""
        draft.checkReply()
        try expect(draft.stage == .review && !draft.canCopy, "A corrected reply still needs human review")
        draft.back()
        let oldMarks = draft.document?.ranges
        draft.back()
        draft.start()
        try expect(draft.document?.ranges == oldMarks && draft.count == 5,
                   "Returning from an unchanged original preserves every mark")
        draft.back()
        draft.editOriginal("A revised message")
        draft.start()
        try expect(draft.count == 0 && !draft.canPreview,
                   "Editing the source invalidates old selection offsets")
        draft.clear()
    }
}
#endif
