#if DEBUG
import AppKit
import CryptoKit
import DaymarkCore
import SwiftUI

@MainActor
enum ProposalFixture {
    /// A different temporary database keeps the proposal demonstrations
    /// out of other modules' task lists and interaction checks.
    static func workspace(_ host: Workspace, empty: Bool = false, long: Bool = false) throws -> Workspace {
        guard host.isPreview else { throw DaymarkError("Expected a proposal preview.") }
        let dir = host.db.url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let db = try Database(url: dir.appendingPathComponent("ProposalFixture.sqlite"))
        let model = Workspace(database: db)
        model.prefs.layout = host.prefs.layout
        model.prefs.appearance = host.prefs.appearance
        model.go(.proposals)
        guard !empty else { return model }
        let service = ProposalService(database: db)
        let calendar = Calendar.current
        let now = model.now
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let next = calendar.date(byAdding: .day, value: 2, to: now)!
        let extensionText = long ? " 서울 사진전 편집회의 사진 선별 작업을 위한 체크리스트 및 Studio review for the international print exhibition" : ""
        let author = long ? "Gemini CLI 서울 사진전 편집과 사진 선별을 위한 개인 에이전트" : "Gemini CLI"
        let article = Note(title: "Print checklist" + extensionText,
                           body: "Allow three days for the binder. Use the smaller cover stock.")
        try db.save(article)
        var first = WorkItem(title: "Review the contact sheets" + extensionText)
        first.day = tomorrow
        first.duration = 30
        first.minute = 11 * 60
        try db.storeTask(first)
        let conflict = WorkItem(title: "Return test prints")
        try db.storeTask(conflict)
        func version<T: Record>(_ type: T.Type, _ id: UUID) throws -> String {
            guard let item = try db.get(type, id: id) else { throw DaymarkError("Missing proposal sample.") }
            let data = try Database.encoder().encode(item)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        let applied = try service.submit(ProposalDraft(id: UUID(), title: "Start the field guide" + extensionText,
            author: "Planner", reason: "Keep the map and photo captions together.", changes: [
                .init("guide", .createProject("Field guide")),
                .init("map", .createTask(.init(title: "Update the walking map", duration: 50, project: "guide"))),
                .init("extras", .createTask(.init(title: "Choose a cover image", duration: 20)))
            ]), now: now.addingTimeInterval(-13000))
        try service.apply(service.review(applied.id), selected: ["guide", "map"], now: now.addingTimeInterval(-12000))

        _ = try service.submit(ProposalDraft(id: UUID(), title: "Move the printer handoff" + extensionText, author: "Claude Code",
            reason: "Give the proof another day to dry before packing.", changes: [
                .init("return", .editTask(conflict.id, version: try version(WorkItem.self, conflict.id), .init(day: next))),
                .init("close", .createTask(.init(title: "Check the courier pickup", after: ["return"]))),
                .init("box", .createTask(.init(title: "Order a new print sleeve")))
            ]), now: now.addingTimeInterval(-5300))
        var changed = conflict
        changed.duration = 25
        try db.storeTask(changed)

        _ = try service.submit(ProposalDraft(id: UUID(), title: "Plan the autumn walk" + extensionText, author: "Codex",
            reason: "Group location checks and route notes in a new project.", changes: [
                .init("walk", .createProject("Autumn walk")),
                .init("route", .createTask(.init(title: "Scout the riverside route", duration: 60, tags: ["outside"], project: "walk"))),
                .init("notes", .createTask(.init(title: "Mark points of interest", project: "walk", after: ["route"])))
            ]), now: now.addingTimeInterval(-1800))

        _ = try service.submit(ProposalDraft(id: UUID(), title: "Make room for the print proof" + extensionText,
            author: author, reason: "Move the review earlier so the studio can check the shortlist before lunch.", changes: [
                .init("review", .editTask(first.id, version: try version(WorkItem.self, first.id),
                    .init(minute: 9 * 60 + 30, duration: 45, priority: 2))),
                .init("proof", .createTask(.init(title: "Prepare a proof for the studio" + extensionText,
                    day: tomorrow, duration: 20, tags: ["print"], after: ["review"]))),
                .init("paper", .appendNote(article.id, version: try version(Note.self, article.id),
                    text: "Test the shortlist on warm white paper before committing to the print run."))
            ]), now: now.addingTimeInterval(-360))
        model.reload()
        return model
    }

    static func pane(_ name: String, model: Workspace, size: NSSize) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        let env = ProcessInfo.processInfo.environment
        do {
            let local = try workspace(model, empty: env["DAYMARK_EMPTY"] == "1", long: env["DAYMARK_LONG"] == "1")
            func pane<V: View>(_ body: V, _ dimensions: NSSize = .zero) -> (AnyView, NSSize) {
                (AnyView(body.environmentObject(local)), dimensions)
            }
            let items = ChangeProposal.sorted(local.items(ChangeProposal.self))
            switch name {
            case "proposalCard": return pane(WidgetCard(module: BoardItem(.proposals)), NSSize(width: 292, height: 270))
            case "proposalImpact":
                if let item = items.first {
                    let review = try ProposalService(database: local.db).review(item.id)
                    return pane(ProposalImpactPanel(value: item, days: review.impact(for: review.allKeys)) { _ in })
                }
            case "proposalRequest": return pane(ProposalRequestSheet())
            case "proposalGuide": return pane(ProposalGuide())
            case "proposalPaste": return pane(ProposalImportSheet { _ in })
            case "proposalBlocked": local.go(.proposals, id: items.filter { $0.state == .pending }.last?.id)
            case "proposalReceipt": local.go(.proposals, id: items.first { $0.state == .applied }?.id)
            case "proposalConfirm", "proposalUndo":
                let undo = name == "proposalUndo"
                if let item = items.first(where: { $0.state == (undo ? .applied : .pending) }) {
                    let review = try ProposalService(database: local.db).review(item.id)
                    let request = ProposalDecision(review, undo ? .undo : .apply, review.allKeys)
                    return pane(ProposalDecisionSheet(request: request) { _ in })
                }
            case "proposalInspector":
                if let item = items.first { return pane(ProposalInspector(value: item) { _ in }.padding(16), size) }
            default: break
            }
            return pane(Shell(), size)
        } catch {
            return (AnyView(Text(error.localizedDescription)), size)
        }
    }
}
#endif
