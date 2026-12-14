import SwiftUI
import DaymarkCore

extension WorkDesk.Tint {
    var color: Color {
        switch self {
        case .blue: return .brand
        case .green: return .tide
        case .violet: return .iris
        case .amber: return .amber
        case .coral: return .coral
        }
    }
}
extension DeskResource.Kind {
    var symbol: String {
        switch self {
        case .folder: return "folder"
        case .document: return "doc.text"
        case .website: return "globe"
        }
    }
}
extension Workspace {
    func deskTitle(_ ref: WorkReference) -> String? {
        guard enabled(ref.kind.module) else { return nil }
        switch ref.kind {
        case .task: return item(WorkItem.self, id: ref.id)?.title
        case .project: return item(Project.self, id: ref.id)?.name
        case .note: return item(Note.self, id: ref.id)?.title
        case .question: return item(ResearchQuestion.self, id: ref.id)?.title
        case .routine: return item(Routine.self, id: ref.id)?.title
        case .run: return item(AgentRun.self, id: ref.id)?.title
        }
    }
    func deskLayout(_ desk: WorkDesk) -> DashboardLayout? {
        guard let id = desk.layout, let result = item(DashboardLayout.self, id: id),
              !result.applying(to: prefs).visibleBoard.isEmpty else { return nil }
        return result
    }
    @discardableResult
    func changeDesk(_ before: WorkDesk?, _ after: WorkDesk?, notice: String) throws -> Bool {
        guard enabled(.desks) else { throw DaymarkError("Enable Desks to make changes.") }
        try DeskService(database: db).replace(before, with: after)
        reload()
        toast(notice) { [weak self] in
            self?.write { db in try DeskService(database: db).replace(after, with: before) }
        }
        return true
    }
}

@MainActor
struct DeskSession {
    struct Result {
        var opened = [UUID]()
        var skipped = [UUID]()
    }
    typealias Opener = @MainActor (URL) async throws -> Void
    let model: Workspace
    let desk: WorkDesk
    let layout: DashboardLayout?
    let targetTitle: String?
    let opener: Opener?

    init(_ model: Workspace, desk: WorkDesk, opener: Opener? = nil) {
        self.model = model
        self.desk = desk
        self.layout = model.deskLayout(desk)
        self.targetTitle = desk.start.flatMap(model.deskTitle)
        self.opener = opener
    }

    func start(resources: [DeskResource.Review], selected: Set<UUID>, apply: Bool,
               useTarget: Bool, goHome: Bool) async throws -> Result {
        guard model.enabled(.desks), apply || useTarget || goHome || !selected.isEmpty else {
            throw DaymarkError("Choose at least one item to open.")
        }
        let service = DeskService(database: model.db)
        let choices = try await Task.detached(priority: .userInitiated) {
            try service.check(desk, reviewed: resources, selected: selected)
        }.value
        guard model.enabled(.desks) else { throw DaymarkError("Desks is off.") }
        model.reload()
        if apply {
            guard let layout, model.deskLayout(desk) == layout else {
                throw DaymarkError("The dashboard layout changed. Check your selections again.")
            }
        }
        if useTarget {
            guard let ref = desk.start, let targetTitle, model.deskTitle(ref) == targetTitle else {
                throw DaymarkError("The destination changed. Check your selections again.")
            }
        }
        if model.isPreview && opener == nil && !choices.isEmpty {
            throw DaymarkError("External resources stay closed in previews.")
        }
        try service.replace(desk, with: desk.opened())
        model.reload()
        var result = Result()
        for row in choices {
            guard model.enabled(.desks) else { result.skipped.append(row.id); continue }
            do {
                let url = try row.checked()
                if let opener { try await opener(url) }
                else {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = false
                    _ = try await NSWorkspace.shared.open(url, configuration: configuration)
                }
                result.opened.append(row.id)
            } catch { result.skipped.append(row.id) }
        }
        return result
    }

    func finish(apply: Bool, useTarget: Bool, goHome: Bool) {
        guard model.enabled(.desks) else { return }
        model.reload()
        if apply, let layout, layout == model.deskLayout(desk) { model.chooseDashboard(layout) }
        if useTarget, let target = desk.start, let targetTitle, targetTitle == model.deskTitle(target) {
            model.openMapRecord(target)
        } else if goHome { model.go(.dashboard) }
    }
}
