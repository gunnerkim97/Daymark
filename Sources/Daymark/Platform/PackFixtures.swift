#if DEBUG
import DaymarkCore
import SwiftUI

@MainActor
enum PackFixtures {
    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview else { throw DaymarkError("Expected a test workspace.") }
        var note = Note(title: "Interview with the station master", body: """
        Before the bridge opened, the first boat left at five. Night workers went home as the fish market opened.
        A private address belongs only in the source.
        """)
        let task = WorkItem(title: "Check the ferry times with the operator")
        let other = Note(title: "Field notebook", body: "At the landing the steps stay wet until noon.")
        let a = try PackSource(note: note).pick("Before the bridge opened, the first boat left at five.")
        let b = try PackSource(task: task).pick(task.title)
        let c = try PackSource(note: other).pick(other.body)
        let d = try PackSource(note: note).pick("Night workers went home as the fish market opened.")
        let suffix = long ? "  /  강 건너 사람들의 이야기와 작업물의 새로운 초상, late evening material" : ""
        let answer = "Open on the landing at dawn [E1]. Let the wet steps [E3] lead into a portrait of the people coming home from work [E4].\n\nThe departure time still needs checking [E2]. There is no evidence about the last crossing [E9]."
        let pack = try PackReceipt(title: "The first crossing" + suffix, clips: [a,b,c,d]).replacingAnswer(answer)
        note.body = "Before the bridge opened, the first boat left at six. Night workers went home as the fish market opened."
        try model.db.save(note)
        try model.db.save(task)
        try model.db.save(other)
        try model.db.save(PackReceipt(title: "Questions for the editor" + suffix, clips: [b]))
        try model.db.save(PackReceipt(title: "Field notes" + suffix, clips: [b,c]))
        try model.db.save(pack)
        model.reload()
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard let pack = model.items(PackReceipt.self).first else { return nil }
        switch name {
        case "packWidget": return (AnyView(PacksWidget().frame(width: 234, height: 200).panel()), .zero)
        case "packAdd": return (AnyView(PackComposer(initial: PackDraft(name: pack.title, clips: pack.clips))), .zero)
        case "packPreview": return (AnyView(PackReaderPreview(receipt: pack)), .zero)
        case "packCheck":
            guard let clip = pack.clips.first else { return nil }
            return (AnyView(PackComparison(clip: clip)), .zero)
        default: return nil
        }
    }
}
#endif
