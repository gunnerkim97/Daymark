import SwiftUI
import DaymarkCore

/// Reuse one immutable data source while a person types. A change to the
/// scope, enabled modules or SQLite revision always rebuilds the input.
struct WorkspaceSearchSource: Hashable {
    let scope: WorkspaceSearch.Kind?
    let revision: Int
    let hidden: Set<WorkspaceSearch.Kind>

    @MainActor init(model: Workspace, scope: WorkspaceSearch.Kind?) {
        self.scope = scope
        self.revision = model.revision
        self.hidden = Set(WorkspaceSearch.Kind.allCases.filter { !$0.available(in: model) })
    }

    private func includes(_ kind: WorkspaceSearch.Kind) -> Bool {
        (scope == nil || scope == kind) && !hidden.contains(kind)
    }

    @MainActor func snapshot(in model: Workspace) async throws -> WorkspaceSearch {
        let projects = includes(.task) || includes(.project) || includes(.milestone)
        if includes(.task) { try await model.prepareSearchRecords(WorkItem.self, for: revision) }
        if projects { try await model.prepareSearchRecords(Project.self, for: revision) }
        if includes(.view) { try await model.prepareSearchRecords(TaskViewRule.self, for: revision) }
        if includes(.question) { try await model.prepareSearchRecords(ResearchQuestion.self, for: revision) }
        if includes(.routine) { try await model.prepareSearchRecords(Routine.self, for: revision) }
        if includes(.run) { try await model.prepareSearchRecords(AgentRun.self, for: revision) }
        if includes(.note) { try await model.prepareSearchRecords(Note.self, for: revision) }
        try Task.checkCancellation()
        guard model.revision == revision else { throw CancellationError() }
        return WorkspaceSearch(
            tasks: includes(.task) ? model.tasks : [],
            notes: includes(.note) ? model.items(Note.self) : [],
            projects: projects ? model.projects : [],
            questions: includes(.question) ? model.items(ResearchQuestion.self) : [],
            routines: includes(.routine) ? model.items(Routine.self) : [],
            runs: includes(.run) ? model.items(AgentRun.self) : [],
            views: includes(.view) ? model.taskViews + TaskViewRule.starters : []
        )
    }
}

extension WorkspaceSearch.Kind {
    var name: String {
        switch self {
        case .task: return "Task"
        case .view: return "Task view"
        case .note: return "Note"
        case .run: return "Agent run"
        case .project: return "Project"
        case .milestone: return "Milestone"
        case .question: return "Research"
        case .routine: return "Routine"
        }
    }

    var image: String {
        switch self {
        case .task: return "circle"
        case .view: return "rectangle.stack"
        case .note: return "doc.text"
        case .run: return "bubble.left"
        case .project: return "folder"
        case .milestone: return "flag"
        case .question: return ModuleID.research.symbol
        case .routine: return "clock"
        }
    }

    var module: ModuleID {
        switch self {
        case .task, .view: return .tasks
        case .note: return .library
        case .run: return .agents
        case .project, .milestone: return .projects
        case .question: return .research
        case .routine: return .routines
        }
    }

    var tint: Color { module.color }
    @MainActor func available(in model: Workspace) -> Bool {
        model.enabled(module)
    }
}
