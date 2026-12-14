import SwiftUI
import DaymarkCore

extension Workspace {
    func openTaskMap(_ id: UUID? = nil, project: UUID? = nil) {
        if let id { go(.tasks, id: id, section: .taskMap); return }
        let included = tasks.filter { project == nil || $0.projectID == project }
        let candidates = included.filter { !$0.waitsFor.isEmpty && !$0.isDone }
        let graph = dependencies
        let last = candidates.filter { graph.unlocks($0.id).allSatisfy(\.isDone) }
        let pick = last.min(by: WorkItem.plannedOrder) ?? candidates.min(by: WorkItem.plannedOrder)
                    ?? included.filter { !$0.isDone }.min(by: WorkItem.plannedOrder) ?? included.first
        go(.tasks, id: pick?.id, section: .taskMap)
    }
}

struct TaskMap: View {
    @EnvironmentObject private var model: Workspace
    @State private var chooser = false
    @State private var mode = Mode.nearby
    @State private var stageFilter = false
    @State private var paths = PathCache()
    private enum Mode: String, CaseIterable {
        case nearby = "Direct links", stages = "All stages", longest = "Longest chain"
    }

    private final class PathCache {
        private var stamp: UUID?
        private var result: Result<TaskPath, Error>?
        private var target: UUID?

        @MainActor func forTask(_ task: WorkItem, model: Workspace) -> Result<TaskPath, Error> {
            let version = model.stamp(WorkItem.self)
            if version == stamp, task.id == target, let result { return result }
            let value = Result { try TaskPath(endingAt: task.id, graph: model.dependencies) }
            stamp = version
            result = value
            target = task.id
            return value
        }
    }

    var body: some View {
        let graph = model.dependencies
        let selected = model.selection.flatMap { graph.items[$0] }
        VStack(alignment: .leading, spacing: 13) {
            ModuleToolbar {
                Button("Task list", systemImage: "chevron.left") { model.go(.tasks) }
                Spacer()
                Button("Choose task", systemImage: "magnifyingglass") { chooser = true }
                    .popover(isPresented: $chooser, arrowEdge: .bottom) {
                        TaskMapPicker(current: model.selection) { id in
                            chooser = false
                            model.openTaskMap(id)
                        }
                    }
                if let selected {
                    PinToBoard(item: BoardItem(taskID: selected.id))
                        .labelStyle(.iconOnly).help("Pin or unpin this task on Dashboard")
                    Button("Edit links", systemImage: "link.badge.plus") { model.editTask(selected) }
                        .buttonStyle(.borderedProminent)
                }
            }
            if let selected {
                switch paths.forTask(selected, model: model) {
                case .failure(let error):
                    EmptyPanel("Check the links", symbol: "link", message: error.localizedDescription)
                        .frame(height: 170).panel()
                case .success(let path):
                    headline(selected)
                    metrics(path)
                    if !path.missing.isEmpty {
                        Label("Some prerequisites are missing. Times cover only available tasks.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.amber)
                    }
                    HStack {
                        Picker("Dependency map", selection: $mode) {
                            ForEach(Mode.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
                        }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 395, alignment: .leading)
                        Spacer(minLength: 2)
                        if mode == .stages {
                            Toggle("Ready only", isOn: $stageFilter).toggleStyle(.checkbox).fixedSize()
                        }
                    }
                    display(path, center: selected).id(selected.id)
                }
            } else {
                VStack(spacing: 13) {
                    EmptyPanel("Choose a task", symbol: "point.3.connected.trianglepath.dotted",
                               message: "Select a task to see what needs to happen first and what it unlocks.")
                    Button("New task") { model.newTask() }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity).frame(height: 224).panel()
                Spacer()
            }
        }
        .onChange(of: model.selection) { stageFilter = false }
    }

    private func headline(_ task: WorkItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.headline).foregroundStyle(.brand)
            Text(task.title).font(.system(size: 17, weight: .semibold)).lineLimit(2).help(task.title)
            Spacer()
            if model.enabled(.projects), let id = task.projectID,
               let project = model.projects.first(where: { $0.id == id && !$0.archived }) {
                Button { model.go(.projects, id: id) } label: {
                    InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint))
                }.buttonStyle(.plain).help(project.name).frame(maxWidth: 172, alignment: .trailing)
            }
        }
    }

    private func metrics(_ path: TaskPath) -> some View {
        HStack(spacing: 0) {
            metric("Open tasks", String(path.openCount), "checklist", .brand) { mode = .stages; stageFilter = false }
                .help("All open tasks needed to finish the selected work")
            Divider().frame(height: 30)
            metric("Ready", String(path.ready.count), "checkmark.circle", .good) {
                mode = .stages; stageFilter = true
            }.help("Work that can start without waiting on another task")
            Divider().frame(height: 30)
            metric("Open effort", Display.minutes(path.totalMinutes), "clock", .tide) { mode = .stages; stageFilter = false }
                .help("Each unfinished task counted once, including this one")
            Divider().frame(height: 30)
            metric("Longest chain", Display.minutes(path.chainMinutes), "link", .iris) { mode = .longest }
                .help("One connected sequence with the largest estimate. Excludes scheduling gaps.")
        }.panel(padding: 11)
    }

    private func metric(_ label: String, _ value: String, _ symbol: String, _ color: Color,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Label(label, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
                Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit().lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func display(_ path: TaskPath, center: WorkItem) -> some View {
        if mode == .nearby {
            TaskNeighborhood(center: center, chain: path.chain)
        } else if path.openCount == 0 {
            EmptyPanel("This task is complete", symbol: "checkmark.circle", message: "Choose Direct links to explore related work.")
                .frame(height: 165).panel()
            Spacer()
        } else {
            TaskMapStages(path: path, chain: mode == .longest, readyOnly: stageFilter)
                .id(mode)
        }
    }
}

private struct TaskMapPicker: View {
    @EnvironmentObject private var model: Workspace
    let current: UUID?
    let select: (UUID) -> Void
    @State private var search = ""
    @State private var all = false
    @State private var finished = false
    @FocusState private var typing: Bool

    var body: some View {
        let graph = model.dependencies
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = model.tasks.filter { task in
            (finished || !task.isDone) && (all || !task.waitsFor.isEmpty || graph.hasDependents(task.id)) &&
            (term.isEmpty || task.title.localizedCaseInsensitiveContains(term) ||
                task.tags.contains { $0.localizedCaseInsensitiveContains(term) })
        }.sorted(by: WorkItem.plannedOrder)
        VStack(alignment: .leading, spacing: 10) {
            TextField("Find a task or tag", text: $search).textFieldStyle(.roundedBorder).focused($typing)
                .onSubmit { if let found = matches.first { select(found.id) } }
            HStack {
                Toggle("Include unlinked", isOn: $all)
                Toggle("Include completed", isOn: $finished)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(matches.prefix(100)) { item in
                        Button { select(item.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.isDone ? "checkmark.circle" : graph.blocked(item) ? "link" : "circle")
                                Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 1)
                                if current == item.id { Image(systemName: "checkmark").foregroundStyle(.brand) }
                            }.padding(.vertical, 7).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(item.title)
                    }
                    if matches.isEmpty {
                        Text("No matches. Try including unlinked tasks.").foregroundStyle(.mutedInk).padding()
                    } else if matches.count > 100 {
                        Text("First 100 results. Refine your search for more.").foregroundStyle(.mutedInk)
                    }
                }
            }.frame(height: 240)
        }.frame(width: 324).padding(16).onAppear { typing = true }
    }
}

struct TaskModule: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        if model.location.section == .taskMap { TaskMap() }
        else { TasksPage() }
    }
}
