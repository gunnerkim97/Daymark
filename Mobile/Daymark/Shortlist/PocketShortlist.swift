import SwiftUI

struct PocketShortlist: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @State private var round: PocketShortlistRound?
    @State private var picked: Set<UUID>?
    @State private var places: Int?
    @State private var allTasks = false
    @State private var restart = false
    @State private var issue: String?
    @State private var draft: ScheduleDraft?
    private let filter: [UUID]?

    init(tasks: [WorkItem]? = nil) {
        filter = tasks?.map(\.id)
    }

    var body: some View {
        let graph = TaskDependencies(store.tasks)
        let visible = allTasks ? nil : filter.map(Set.init)
        let projects = Dictionary(uniqueKeysWithValues: store.projects.map { ($0.id, $0.name) })
        NavigationStack {
            Group {
                if let round {
                    if round.current(in: graph, visible: visible) {
                        PocketShortlistComparison(round: round, projects: projects) { action in
                            change(round, action: action)
                        } open: { taskID in
                            open(taskID, from: round, visible: visible)
                        }
                    } else {
                        ContentUnavailableView {
                            Label("The list changed", systemImage: "arrow.triangle.2.circlepath")
                        } description: {
                            Text("An original task changed or now has an unfinished prerequisite. Review the latest tasks before comparing again.")
                        } actions: {
                            Button("Review tasks") { self.round = nil }.buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    let source = !allTasks ? filter?.compactMap { graph.items[$0] } ?? store.tasks : store.tasks
                    PocketShortlistPicker(tasks: source, graph: graph, projects: projects,
                                          canExpand: filter.map { $0.count < store.tasks.count } ?? false,
                                          allTasks: $allTasks, picked: $picked, places: $places) { tasks, count in
                        do {
                            round = try PocketShortlistRound(tasks: tasks, target: count)
                            picked = Set(tasks.map(\.id))
                            places = count
                        } catch { issue = error.localizedDescription }
                    }
                }
            }
            .navigationTitle(round == nil ? "Choose between two" : "Shortlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(round == nil ? "Cancel" : "Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("shortlist.close")
                }
                if let round {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Start over") {
                            if round.plan.canUndo { restart = true } else { self.round = nil }
                        }
                    }
                }
            }
            .confirmationDialog("Clear comparisons and change the task list?", isPresented: $restart, titleVisibility: .visible) {
                Button("Clear comparisons", role: .destructive) { round = nil }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Check the shortlist", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("OK") { issue = nil }
            } message: { Text(issue ?? "") }
            .sheet(item: $draft) { $0.editor }
        }
    }

    private func change(_ displayed: PocketShortlistRound, action: (inout TaskShortlist) throws -> Void) {
        // Rapid taps should never answer a different question than the one shown.
        guard displayed.plan == round?.plan else { return }
        var next = displayed
        do {
            try action(&next.plan)
            round = next
        } catch { issue = error.localizedDescription }
    }

    private func open(_ id: UUID, from displayed: PocketShortlistRound, visible: Set<UUID>?) {
        guard displayed.plan == round?.plan else { return }
        do {
            let task = try displayed.verifiedTask(id, in: store.database, visible: visible)
            draft = ScheduleDraft(task)
        } catch {
            store.attempt { try store.refresh() }
            issue = error.localizedDescription
        }
    }
}
