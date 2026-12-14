import SwiftUI
import DaymarkCore

extension Workspace {
    func open(_ link: DaymarkLink) throws {
        guard modal == nil else { throw DaymarkError("Finish the open sheet first.") }
        func require(_ page: ModuleID) throws {
            if !enabled(page) { throw DaymarkError("Enable \(page.title) in Settings first.") }
        }
        func find<T: Record>(_ type: T.Type, _ id: UUID, page: ModuleID) throws -> T {
            try require(page)
            guard let record = item(type, id: id) else {
                throw DaymarkError("This link does not match a saved item in this workspace.")
            }
            return record
        }
        switch link {
        case .today:
            try require(.tasks)
            go(.tasks, date: now)
        case .planner(let date):
            try require(.planner)
            go(.planner, date: date)
        case .clip(let recording, let id):
            let source = try find(ListeningRecording.self, recording, page: .listening)
            guard source.clips.contains(where: { $0.id == id }) else { throw DaymarkError("This clip no longer exists.") }
            go(.listening, id: recording, section: .listeningClip(id))
        case .record(let kind, let id):
            switch kind {
            case .task: editTask(try find(WorkItem.self, id, page: .tasks))
            case .view:
                try require(.tasks)
                guard taskView(id: id) != nil else { throw DaymarkError("This task view no longer exists.") }
                go(.tasks, id: id)
            case .note:
                _ = try find(Note.self, id, page: .library)
                go(.library, id: id)
            case .project:
                let page: ModuleID = enabled(.projects) ? .projects : .tasks
                let project = try find(Project.self, id, page: page)
                if project.archived { modal = .project(project) }
                else { go(page, id: id) }
            case .question:
                _ = try find(ResearchQuestion.self, id, page: .research)
                go(.research, id: id)
            case .run:
                _ = try find(AgentRun.self, id, page: .agents)
                go(.agents, id: id)
            case .routine:
                _ = try find(Routine.self, id, page: .routines)
                go(.routines, id: id)
            }
        case .capture(let text):
            try require(.tasks)
            let clean = try DaymarkLink.selection(text)
            if clean.contains(where: \.isNewline) || clean.count > 512 {
                modal = .batch(activeProjectID, clean)
            } else {
                modal = .selection(clean)
            }
        }
    }

    func copyLink(_ link: DaymarkLink) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(link.address, forType: .string) {
            toast("Daymark link copied")
        }
    }
}

struct CopyRecordLink: View {
    @EnvironmentObject private var model: Workspace
    let kind: DaymarkLink.Kind
    let id: UUID

    init(_ kind: DaymarkLink.Kind, _ id: UUID) {
        self.kind = kind
        self.id = id
    }

    var body: some View {
        Button("Copy Daymark link", systemImage: "link") { model.copyLink(.record(kind, id)) }
            .help("Open this item on this Mac")
    }
}

/// macOS delivers just the selected text on a dedicated service pasteboard.
/// The general pasteboard is never read automatically.
@MainActor
final class SelectionServices: NSObject {
    weak var model: Workspace?
    var prepare: (() -> Bool)?

    @objc(captureSelection:userData:error:)
    func captureSelection(_ pasteboard: NSPasteboard, userData: String?, error failure: AutoreleasingUnsafeMutablePointer<NSString?>) {
        do {
            guard let model, let text = pasteboard.string(forType: .string) else {
                throw DaymarkError("Select plain text in the source app.")
            }
            guard prepare?() == true, model.modal == nil else {
                throw DaymarkError("Finish the open Daymark sheet before capturing a selection.")
            }
            if userData == "transform" {
                try model.transformSelection(text)
            } else if userData == "note" {
                guard model.enabled(.library) else { throw DaymarkError("Enable Library in Daymark Settings first.") }
                model.modal = .selectedNote(try DaymarkLink.note(from: text))
            } else {
                try model.open(.capture(text))
            }
        } catch {
            failure.pointee = error.localizedDescription as NSString
        }
    }
}
