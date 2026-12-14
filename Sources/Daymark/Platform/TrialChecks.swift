#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

extension InteractionChecks {
    func trialChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, window.alphaValue == 0 else {
            throw DaymarkError("Use an invisible trial fixture.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Trials.sqlite"))
        let local = Workspace(database: db)
        let second = try Database(url: db.url)

        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let root = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = root
            panel.setFrameOrigin(NSPoint(x: -15100, y: -15100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(460))
            return panel
        }

        var previous = Preferences()
        previous.order.removeAll { $0 == .trials }
        previous.hiddenWidgets.remove(.trials)
        try db.save(previous)
        local.reload()
        let item = BoardItem(.trials)
        try expect(local.prefs.order.contains(.trials) && !local.prefs.widgets.contains(.trials), "Trials stay off an older board")
        try expect(local.prefs.sizes(item) == [.glance, .standard, .wide, .tall, .large], "All five trial footprints")
        try expect(local.prefs.styles(item) == [.standard, .trialResults], "Trial queue and results can be paired")
        let empty = try await host(TrialsWidget(glance: true).frame(width: 234, height: 56))
        try await click(empty, x: 117, y: 28)
        try expect(local.location.section == .trialNew && local.trials.isEmpty, "Empty trial action opens a blank draft")
        empty.orderOut(nil)
        local.go(.dashboard)
        try TrialFixture.install(local, long: true)
        guard let current = local.nextTrial(results: false), let finished = local.nextTrial(results: true) else {
            throw DaymarkError("Incomplete trial fixture.")
        }
        let queue = try await host(TrialsWidget(glance: true).frame(width: 234, height: 56))
        try await click(queue, x: 117, y: 28)
        try expect(local.selection == current.id && local.location.section == .trialCases(.outcome(.ready)), "Review queue opens exact pending cases")
        queue.orderOut(nil)
        let result = try await host(TrialsWidget(glance: true, results: true).frame(width: 234, height: 56))
        try await click(result, x: 117, y: 28)
        try expect(local.selection == finished.id && local.location.section == .trialCases(.outcome(.loss)), "Losses open the exact revealed filter")
        result.orderOut(nil)
        let report = try local.trialService.report(finished)
        try expect(report.rows.map(\.outcome) == [.win, .win, .loss, .tie, .abstained, .missing], "Six independent outcomes")
        for width in [234.0, 504.0] {
            let standard = try await host(TrialsWidget(results: true).frame(width: width, height: 200))
            try await click(standard, x: 84, y: 118)
            try expect(local.selection == finished.id && local.location.section == .trialCases(.outcome(.win)), "Trial win filter at \(width) points")
            standard.orderOut(nil)
        }
        let next = current.plan.cases[1].id
        let grade = try await host(TrialGradingSheet(current, caseID: next))
        let pair = try local.trialService.pair(current, caseID: next)
        let tree = trialLabels(grade)
        guard let delegate = NSApp.delegate as? DaymarkDelegate else {
            throw DaymarkError("Missing menu fixture.")
        }
        let bar = delegate.buildMenu(install: false)
        let items = bar.items.flatMap { $0.submenu?.items ?? [] }
        let menu = items.map(\.title)
        try expect(menu.contains(ModuleID.trials.title), "Trials appear by module name in the app menu")
        let collisions = items.contains { item in
            item.keyEquivalentModifierMask == [.command, .shift] && ["a", "e", "k"].contains(item.keyEquivalent.lowercased())
        }
        try expect(!collisions, "Trial shortcuts are distinct from app menu commands")
        for word in [current.plan.title, "Aster Engine", "Birch Engine", "Private baseline", "Private revised"] {
            try expect(!([grade.title] + tree + menu).contains { $0.contains(word) }, "No trial attribution in title, menus or accessibility tree")
        }
        try expect(tree.contains(where: { $0.contains("Answer A") }) && tree.contains(where: { $0.contains("Answer B") }),
                   "Blind review announces both neutral side labels")
        let exposed = ["Answer A", pair.a, "Answer B", pair.b]
        try expect(tree.filter(exposed.contains) == exposed, "Both full answer values are exposed in blind order")
        try await key(grade, "e", code: 14, flags: [.command, .shift])
        let after = try second.get(BlindTrial.self, id: current.id)
        try expect(after?.grade(for: next) == .identified, "Keyboard identity flag persists independently")
        let following = current.plan.cases[2].id
        try await key(grade, "k", code: 40, flags: [.command, .shift])
        try expect(try second.get(BlindTrial.self, id: current.id)?.grade(for: following) == .abstain, "Keyboard abstain moves to the following pair")
        grade.orderOut(nil)
        var plan = TrialFixture.sample(long: false)
        plan.cases = Array(plan.cases[1...2])
        var source = AgentRun(title: "Private run title", agent: "Private connection", provider: .external)
        source.status = .completed
        source.output = "Check that the date stays unchanged after reopening."
        source.prompt = plan.cases[1].input
        try db.save(source)
        local.reload()
        let service = local.trialService
        var linkedAnswer: TrialAnswer?
        let picker = try await host(TrialRunPicker(arm: .baseline, candidate: plan.baseline, input: plan.cases[1].input) {
            linkedAnswer = $0
        })
        try trialCapture(picker, name: "trialRunList")
        try await click(picker, x: 230, y: 340)
        try trialCapture(picker, name: "trialRunReview")
        try await key(picker, "\r", code: 36, flags: [])
        try expect(linkedAnswer == nil, "Run selection requires confirmation of candidate and input")
        try await click(picker, x: 26, y: 75)
        try await key(picker, "\r", code: 36, flags: [])
        try expect(linkedAnswer?.reference?.id == source.id, "Confirmation links the exact reviewed run")
        picker.orderOut(nil)
        plan.cases[1].baseline = linkedAnswer
        let draft = try await host(TrialEditor(plan, index: 1))
        try await key(draft, "\r", code: 36, flags: [])
        guard let saved = try second.all(BlindTrial.self).first, saved.plan == plan else {
            throw DaymarkError("Trial draft did not save the selected run.")
        }
        try expect(saved.phase == .draft, "Draft save leaves the review unstarted")
        draft.orderOut(nil)
        let attempt = try service.start(saved)
        local.reload()
        let marks = try await host(TrialGradingSheet(attempt, caseID: plan.cases[0].id))
        try await key(marks, "\r", code: 36, flags: [])
        try expect(try second.get(BlindTrial.self, id: attempt.id)?.events.isEmpty == true,
                   "Return cannot score unchecked answers")
        for y in [264.0, 216.0] {
            for x in [334.0, 470.0] { try await click(marks, x: x, y: y) }
        }
        try await key(marks, "\r", code: 36, flags: [])
        guard let scored = try second.get(BlindTrial.self, id: attempt.id) else {
            throw DaymarkError("Missing saved grade.")
        }
        try expect(scored.grade(for: plan.cases[0].id)?.verdict(plan.checks) == .tie, "Four check clicks and Return save a tie")
        let linked = trialLabels(marks)
        try expect(linked.contains(source.output) && !linked.contains(source.agent) && !linked.contains(source.title),
                   "A linked answer appears without its source name")
        local.prefs.disabled.insert(.agents)
        try await Task.sleep(for: .milliseconds(290))
        try expect(!trialLabels(marks).contains(source.output), "Turning off Agents hides the linked answer")
        local.prefs.disabled.remove(.agents)
        try await Task.sleep(for: .milliseconds(290))
        try expect(trialLabels(marks).contains(source.output), "Unchanged linked answers return when enabled")
        try second.delete(AgentRun.self, id: source.id)
        local.reload()
        try await Task.sleep(for: .milliseconds(290))
        try expect(!trialLabels(marks).contains(source.output), "A removed run disappears from the active review")
        marks.orderOut(nil)
        _ = try service.remove(scored)
        local.reload()
        local.prefs.disabled.insert(.trials)
        try expect(local.trials.isEmpty && local.nextTrial(results: true) == nil && local.page == .dashboard,
                   "Disabled trials close private routes")
        try expect(try second.all(BlindTrial.self).count == 3, "Disabling trials preserves drafts and grades")
    }

    private func trialCapture(_ panel: SnapshotWindow, name: String) throws {
        let env = ProcessInfo.processInfo.environment
        guard env["DAYMARK_TRIAL_CHECKS"] == "1", let path = env["DAYMARK_PREVIEW"],
              panel.alphaValue == 0, panel.frame.maxX < 0, panel.frame.maxY < 0,
              let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            throw DaymarkError("Unable to capture the trial picker.")
        }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
    }

    /// Read the in-process native accessibility tree. Never request permission
    /// to inspect other apps or use a system-wide accessibility bridge.
    private func trialLabels(_ window: NSWindow) -> [String] {
        var seen = Set<ObjectIdentifier>()
        var labels = [String]()
        func walk(_ object: Any, depth: Int) {
            guard depth < 24, seen.insert(ObjectIdentifier(object as AnyObject)).inserted else { return }
            let element = object as? NSAccessibilityProtocol
            if let element {
                labels += [element.accessibilityTitle(), element.accessibilityLabel(), element.accessibilityHelp(),
                           element.accessibilityValue() as? String, (element.accessibilityValue() as? NSAttributedString)?.string].compactMap { $0 }
                for child in element.accessibilityChildren() ?? [] { walk(child, depth: depth + 1) }
            }
            if let view = object as? NSView {
                for child in view.subviews { walk(child, depth: depth + 1) }
            }
        }
        if let content = window.contentView { walk(content, depth: 0) }
        return labels
    }
}
#endif
