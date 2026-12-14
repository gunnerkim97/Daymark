import SwiftUI
import DaymarkCore

extension WorkReference.Kind {
    var module: ModuleID {
        switch self {
        case .project: return .projects
        case .note: return .library
        case .question: return .research
        case .task: return .tasks
        case .run: return .agents
        case .routine: return .routines
        }
    }
    var tint: Color {
        switch self {
        case .project: return .tide
        case .task: return .brand
        case .note: return .good
        case .question: return .coral
        case .run: return .iris
        case .routine: return .amber
        }
    }
    var symbol: String {
        switch self {
        case .project: return "folder"
        case .note: return "doc.text"
        case .task: return "checkmark.circle"
        default: return module.symbol
        }
    }
}

extension Workspace {
    func openMap(_ ref: WorkReference) {
        guard enabled(.workspaceMap), enabled(ref.kind.module) else { return }
        go(.workspaceMap, id: ref.id, section: .mapItem(ref))
    }
    func openMapRecord(_ ref: WorkReference) {
        do { try open(ref.link) } catch { report(error) }
    }
}

@MainActor
final class WorkspaceMapCache {
    struct Stamp: Equatable {
        let enabled: Set<ModuleID>
        let versions: [UUID?]
    }
    private var ready: (stamp: Stamp, graph: WorkspaceGraph)?
    private var building: (stamp: Stamp, task: Task<WorkspaceGraph, Never>)?

    func stamp(in model: Workspace) -> Stamp {
        let enabled = Set(WorkReference.Kind.allCases.map(\.module).filter(model.enabled))
        return Stamp(enabled: enabled, versions: [
            enabled.contains(.tasks) ? model.stamp(WorkItem.self) : nil,
            enabled.contains(.projects) ? model.stamp(Project.self) : nil,
            enabled.contains(.library) ? model.stamp(Note.self) : nil,
            enabled.contains(.research) ? model.stamp(ResearchQuestion.self) : nil,
            enabled.contains(.agents) ? model.stamp(AgentRun.self) : nil,
            enabled.contains(.routines) ? model.stamp(Routine.self) : nil,
            enabled.contains(.routines) ? model.stamp(RoutineRun.self) : nil
        ])
    }

    func graph(for stamp: Stamp, in model: Workspace) async -> WorkspaceGraph {
        if let ready, ready.stamp == stamp { return ready.graph }
        if let building, building.stamp == stamp { return await building.task.value }
        let enabled = stamp.enabled
        let input = WorkspaceGraph.Input(
            tasks: enabled.contains(.tasks) ? model.tasks : [],
            projects: enabled.contains(.projects) ? model.projects : [],
            notes: enabled.contains(.library) ? model.items(Note.self) : [],
            questions: enabled.contains(.research) ? model.items(ResearchQuestion.self) : [],
            agents: enabled.contains(.agents) ? model.items(AgentRun.self) : [],
            routines: enabled.contains(.routines) ? model.items(Routine.self) : [],
            attempts: enabled.contains(.routines) ? model.items(RoutineRun.self) : [])
        let task = Task.detached(priority: .userInitiated) { WorkspaceGraph(input) }
        building = (stamp, task)
        let result = await task.value
        if building?.stamp == stamp {
            ready = (stamp, result)
            building = nil
        }
        return result
    }
}

struct WorkspaceMapSnapshot<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    @State private var snapshot: (stamp: WorkspaceMapCache.Stamp, graph: WorkspaceGraph)?
    @ViewBuilder var content: (WorkspaceGraph) -> Content

    var body: some View {
        let stamp = model.mapCache.stamp(in: model)
        Group {
            if let snapshot, snapshot.stamp == stamp {
                content(snapshot.graph)
            } else {
                ProgressView("Reading links…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.task(id: stamp) {
            if let snapshot, snapshot.stamp == stamp { return }
            let graph = await model.mapCache.graph(for: stamp, in: model)
            guard !Task.isCancelled else { return }
            snapshot = (stamp, graph)
        }
    }
}

extension WorkspaceGraph {
    /// Favor well-connected recent records. Never save an inferred selection.
    var suggestedRoot: WorkVertex? {
        var best: WorkVertex?
        var bestScore = 0
        for candidate in search(connected: true, limit: 120) {
            // Prefer a mix of kinds, then enough links for one useful view.
            let peers = neighbors(of: candidate.id)
            let kinds = Set(peers.prefix(24).map { $0.vertex.kind })
            let score = kinds.count * 12 + min(6, peers.count)
            if score > bestScore { best = candidate; bestScore = score }
        }
        return best ?? search(limit: 1).first
    }
}

struct OpenWorkspaceMap: View {
    @EnvironmentObject private var model: Workspace
    let root: WorkReference
    init(_ kind: WorkReference.Kind, _ id: UUID) { self.root = WorkReference(kind, id) }
    var body: some View {
        if model.enabled(.workspaceMap) && model.enabled(root.kind.module) {
            Button("Show connections", systemImage: ModuleID.workspaceMap.symbol) { model.openMap(root) }
        }
    }
}
