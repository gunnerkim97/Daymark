#if DEBUG
import DaymarkCore
import SwiftUI

@MainActor
enum DeskFixture {
    static func install(_ model: Workspace, long: Bool = false) throws {
        guard model.isPreview else { throw DaymarkError("Desks fixtures are for previews only.") }
        let layout = DashboardLayout(name: "Writing and references", widgets: [.tasks, .library, .focus, .research], wide: [.library])
        try model.db.save(layout)
        let project = model.items(Project.self).first
        let note = model.items(Note.self).first
        let task = model.items(WorkItem.self).first
        let base = model.db.url.deletingLastPathComponent()
        let folder = base.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = base.appendingPathComponent("Production notes.md")
        try Data("A sample".utf8).write(to: file)
        let local = try DeskResource(file: file)
        let audio = try DeskResource(file: folder)
        let council = try DeskResource(website: "https://example.org/harbour/archive", label: "Historical society")
        let route = try DeskResource(website: "https://example.org/routes/1964", label: "Ferry crossings")
        let contact = try DeskResource(website: "https://example.org/press/request", label: "Press enquiries")
        let suffix = long ? " and the story of the last train, as told by people who rode it" : ""
        let values = [
            WorkDesk(title: "Harbour research" + suffix, intent: "Check the passenger lists against the 1964 ferry timetable.",
                     start: project.map { WorkReference(.project, $0.id) }, layout: layout.id, resources: [council, route]),
            WorkDesk(title: "Interviews" + suffix, intent: "Listen for changes in the night shift since the bridge opened.",
                     tint: .green, start: note.map { WorkReference(.note, $0.id) }, resources: [audio, local, contact]),
            WorkDesk(title: "Print proof" + suffix, intent: "Match the photo captions to the final page order.",
                     tint: .violet, start: task.map { WorkReference(.task, $0.id) }, resources: [local]),
            WorkDesk(title: "Publication" + suffix, intent: "Confirm reproduction rights before the press deadline.",
                     tint: .coral, layout: layout.id, resources: [local, contact])
        ]
        for (i, value) in values.enumerated() {
            var desk = value.opened(at: model.now.addingTimeInterval(-3600 * [1.3, 5, 26, 81][i]))
            if i == 3 { desk.discloseSummary = true }
            try model.db.save(desk)
        }
        model.reload()
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        let desk = model.recentDesks.first
        switch name {
        case "deskWidget", "deskWide", "deskMini":
            let width: CGFloat = name == "deskWide" ? 611 : name == "deskMini" ? 256 : 301
            return (AnyView(WidgetCard(module: BoardItem(.desks))), NSSize(width: width, height: 270))
        case "deskReview":
            guard let desk else { return nil }
            return (AnyView(DeskReviewSheet(DeskSession(model, desk: desk))), .zero)
        case "deskEditor":
            return (AnyView(DeskEditor(DeskDraft(original: desk)) { _ in }), .zero)
        default: return nil
        }
    }
}
#endif
