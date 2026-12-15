#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func answerComparisonChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a preview workspace.") }
        let before = model.items(AgentRun.self).count
        let (group, profile) = try AnswerComparisonFixture.make(model)
        let original = group.runs[0]
        let connection = try Database(url: model.db.url)
        let ids = Set(group.runs.map(\.id))
        var panels = [SnapshotWindow]()
        defer {
            for panel in panels { panel.orderOut(nil) }
            model.go(.dashboard)
            try? connection.transaction {
                for run in try connection.all(AgentRun.self) where ids.contains(run.id) || run.profileID == profile.id {
                    try connection.delete(AgentRun.self, id: run.id)
                }
                try connection.delete(AgentProfile.self, id: profile.id)
            }
            model.reload()
        }

        func display<V: View>(_ view: V) async throws -> SnapshotWindow {
            let host = NSHostingView(rootView: view.environmentObject(model).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.contentView = host
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.setFrameOrigin(NSPoint(x: -14500, y: -14500))
            panels.append(panel)
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(440))
            return panel
        }

        let page = WorkerStatusPage(runs: group.runs, taskID: .constant(nil))
        let comparison = try await display(page.padding(22).frame(width: 980, height: 670))
        // SwiftUI draws the buttons itself in an offscreen window. Wait for
        // each page's native search field to identify when its layout is ready.
        func waitForSearchField(_ placeholder: String) async throws {
            func visible(in view: NSView) -> Bool {
                if let field = view as? NSTextField, field.placeholderString == placeholder {
                    return field.isEditable && !field.isHiddenOrHasHiddenAncestor && !field.visibleRect.isEmpty
                }
                return view.subviews.contains(where: visible)
            }
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(8))
            while clock.now < deadline {
                if let content = comparison.contentView, visible(in: content) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw DaymarkError("Missing search field: " + placeholder)
        }
        try await waitForSearchField("Find a worker or task")
        try await click(comparison, x: 778, y: 670 - 34)
        try await waitForSearchField("Find a word, date or number in the passages")
        try await click(comparison, x: 928, y: 670 - 221)
        try expect(model.page == .agents && model.selection == group.runs[1].id,
                   "Second comparison card links to the original worker")
        comparison.orderOut(nil)

        var selection: [UUID] = []
        let initial = Array(group.runs.prefix(2).map(\.id))
        let choices = try await display(AnswerComparisonPicker(runs: group.runs, selected: initial) { selection = $0 })
        try await click(choices, x: 58, y: choices.frame.height - 142)
        try await key(choices, "\r", code: 36, flags: [])
        try expect(selection.isEmpty, "A single remaining answer cannot be compared")
        try await click(choices, x: 58, y: choices.frame.height - 345)
        try await key(choices, "\r", code: 36, flags: [])
        try expect(selection == Array(group.runs.suffix(2).map(\.id)), "Choose and label the other pair in order")
        choices.orderOut(nil)

        let full = try AnswerComparison.compare(group.runs)
        var passage: AnswerComparison.Selection?
        let picker = try await display(AnswerPassageEditor(answer: full.answers[0]) { passage = $0 })
        func reader(in view: NSView) -> NSTextView? {
            if let value = view as? NSTextView, value.string == original.output { return value }
            return view.subviews.lazy.compactMap { reader(in: $0) }.first
        }
        guard let root = picker.contentView, let reader = reader(in: root) else {
            throw DaymarkError("Missing answer passage reader.")
        }
        reader.setSelectedRange(NSRange(location: 0, length: 0))
        try await key(picker, "\r", code: 36, flags: [])
        try expect(passage == nil, "An empty selection cannot reuse an earlier passage")
        let excerpt = "the empty terminal"
        reader.setSelectedRange((original.output as NSString).range(of: excerpt))
        try await Task.sleep(for: .milliseconds(150))
        try await key(picker, "\r", code: 36, flags: [])
        guard let passage else { throw DaymarkError("Missing answer selection.") }
        let report = try AnswerComparison.compare(group.runs, passages: [original.id: passage])
        try expect(report.answers.first?.text == excerpt && !reader.isEditable, "Use precisely the highlighted answer passage")
        picker.orderOut(nil)

        let form = try await display(AnswerComparisonEditor(report: report, profile: profile.id))
        try await key(form, "\r", code: 36, flags: .command)
        try await key(form, "\r", code: 36, flags: .command)
        try expect(try connection.all(AgentRun.self).count == before + ids.count,
                   "Repeated Command-Return leaves the comparison read-only")
        var changed = original
        changed.output += " Revised."
        try connection.save(changed)
        try await key(form, "s", code: 1, flags: .command)
        try expect(try connection.all(AgentRun.self).count == before + ids.count,
                   "Changed original blocks submission, including edits outside the selection")
        form.orderOut(nil)
        try connection.save(original)
        let second = try await display(AnswerComparisonEditor(report: report, profile: profile.id))
        try await key(second, "\r", code: 36, flags: .command)
        // The preview workspace stops before creating a transport.
        try await key(second, "s", code: 1, flags: .command)
        let newRuns = try connection.all(AgentRun.self).filter { $0.profileID == profile.id }
        try expect(newRuns.count == 1 && newRuns[0].status == .queued &&
                   newRuns[0].comparison?.references == report.references &&
                   newRuns[0].prompt.contains(excerpt) && !newRuns[0].prompt.contains("timetable"),
                   "Command-S queues exactly the reviewed passages in an isolated run")
        try expect(model.selection == newRuns[0].id, "Open the new synthesis without changing an original")
        guard let receipt = newRuns[0].comparison else { throw DaymarkError("Missing synthesis receipt.") }
        var reopened: AnswerComparisonGroup?
        let detail = AnswerComparisonSources(receipt: receipt, prompt: newRuns[0].prompt) { reopened = $0 }
        let sources = try await display(detail.frame(width: 610))
        try await click(sources, x: 514, y: sources.frame.height - 30)
        try expect(reopened?.initialPassages[original.id] == passage &&
                   reopened?.initialSelection == group.runs.map(\.id), "Compare again preserves letters and passages")
    }
}
#endif
