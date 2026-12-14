import SwiftUI
import DaymarkCore

struct HandoffBadge: View {
    @EnvironmentObject private var model: Workspace
    let width: CGFloat

    var body: some View {
        let count = model.enabled(.tasks) ? model.items(TaskHandoff.self).count : 0
        if count > 0 {
            Button {
                guard model.enabled(.tasks) else { return }
                model.modal = .handoff(nil)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bookmark.fill").font(.system(size: 12))
                    if width >= 940 { Text("Pick up").fontWeight(.medium) }
                    if width > 550 {
                        Text(count > 99 ? "99+" : "\(count)").font(.caption.weight(.semibold)).monospacedDigit()
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                            .background(.paper, in: Capsule())
                    }
                }.foregroundStyle(.iris).padding(.horizontal, 9).frame(height: 34)
                    .background(Color.iris.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).fixedSize()
                .accessibilityLabel("Pick up work, \(count) task bookmarks")
                .help("Pick up work from task bookmarks")
        }
    }
}

struct HandoffProjectTag: View {
    @EnvironmentObject private var model: Workspace
    let id: UUID?
    var dense = true
    var body: some View {
        if let id, model.enabled(.projects), let project = model.item(Project.self, id: id) {
            InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: dense)
                .frame(maxWidth: dense ? 152 : 124, alignment: .leading)
        }
    }
}

struct HandoffMenuAction: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    var body: some View {
        let marked = model.items(TaskHandoff.self).contains { $0.taskID == task.id }
        if model.enabled(.tasks), marked || !task.isDone {
            Button(marked ? "Pick up work…" : "Bookmark task…", systemImage: marked ? "bookmark.fill" : "bookmark") {
                guard model.enabled(.tasks) else { return }
                model.modal = .handoff(task.id)
            }
        }
    }
}

struct HandoffSheet: View {
    @EnvironmentObject private var model: Workspace
    let taskID: UUID?
    @State private var selected: UUID?
    @State private var choosing = false
    @State private var edit: HandoffDraft?
    @State private var opened = false

    var body: some View {
        Group {
            if !model.enabled(.tasks) {
                VStack(spacing: 18) {
                    EmptyPanel("Tasks is off", symbol: "bookmark",
                               message: "Turn on Tasks in Settings to use bookmarks.")
                    Button("Close") { model.modal = nil }.keyboardShortcut(.cancelAction)
                }
            } else if let edit {
                HandoffEditor(draft: edit) {
                    self.edit = nil
                    if selected == nil && !choosing { model.modal = nil }
                }.id(edit.task.id)
            } else if choosing {
                HandoffTaskPicker { task in
                    if hasMark(task.id) {
                        selected = task.id
                        choosing = false
                    } else { edit = HandoffDraft(task: task) }
                } back: { choosing = false }
            } else if let selected {
                if let mark = marks.first(where: { $0.taskID == selected }) {
                    HandoffDetail(mark: mark, back: { self.selected = nil }) { task in
                        edit = HandoffDraft(task: task, original: mark)
                    }.id(mark.revision)
                } else {
                    VStack(spacing: 16) {
                        EmptyPanel("Bookmark unavailable", symbol: "bookmark",
                                   message: "This bookmark or task has been removed.")
                        HStack {
                            Button("All bookmarks") { self.selected = nil }
                            Button("Close") { model.modal = nil }.keyboardShortcut(.cancelAction)
                        }
                    }
                }
            } else {
                HandoffShelf(bookmarks: marks, choose: { selected = $0 }, create: { choosing = true })
            }
        }.padding(20).frame(width: 562, height: 492).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear {
                guard !opened, model.enabled(.tasks) else { return }
                opened = true
                if let taskID {
                    if !hasMark(taskID), let row = model.dependencies.items[taskID], !row.isDone {
                        edit = HandoffDraft(task: row)
                    } else { selected = taskID }
                } else if marks.count == 1 { selected = marks.first?.taskID }
            }
    }

    private var marks: [TaskHandoff] { model.items(TaskHandoff.self).sorted { $0.savedAt > $1.savedAt } }
    private func hasMark(_ id: UUID) -> Bool { marks.contains { $0.taskID == id } }
}

private struct HandoffShelf: View {
    @EnvironmentObject private var model: Workspace
    let bookmarks: [TaskHandoff]
    let choose: (UUID) -> Void
    let create: () -> Void
    @State private var query = ""
    @State private var openOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Pick up work", systemImage: "bookmark.fill").font(.system(size: 18, weight: .semibold))
                Spacer()
                if !bookmarks.isEmpty {
                    Button("Bookmark task…", systemImage: "plus", action: create).keyboardShortcut("n", modifiers: [.command, .option])
                }
            }
            if bookmarks.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 28, weight: .medium)).foregroundStyle(.iris)
                        .frame(width: 62, height: 62).background(Color.iris.opacity(0.08), in: Circle())
                    Text("Leave yourself a place to return to").font(.title3.weight(.semibold))
                    Text("Choose one task, write your next action and keep the notes or agent runs you’ll need beside it.")
                        .foregroundStyle(.mutedInk).frame(width: 343).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    if model.tasks.contains(where: { !$0.isDone }) {
                        Button("Bookmark task…", systemImage: "plus", action: create).buttonStyle(.borderedProminent)
                    } else {
                        Button("New task", systemImage: "plus") { model.modal = .capture }.buttonStyle(.borderedProminent)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                HStack {
                    TextField(model.enabled(.projects) ? "Find a task, project or next action" : "Find a task or next action", text: $query)
                    Toggle("Open tasks", isOn: $openOnly).toggleStyle(.button)
                }
                let rows = filtered
                if rows.isEmpty {
                    EmptyPanel("No matches", symbol: "magnifyingglass", message: "Try another search or include completed tasks.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(rows) { mark in
                                card(mark, task: model.dependencies.items[mark.taskID])
                            }
                        }.padding(.trailing, 3).padding(.bottom, 4)
                    }
                }
            }
            HStack {
                if !bookmarks.isEmpty {
                    Text(bookmarks.count == 1 ? "1 bookmark" : "\(bookmarks.count) bookmarks")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer()
                Button("Close") { model.modal = nil }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private var filtered: [TaskHandoff] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = model.dependencies.items
        let projects = Set((!term.isEmpty && model.enabled(.projects) ? model.projects : []).filter {
            $0.name.localizedCaseInsensitiveContains(term)
        }.map(\.id))
        return bookmarks.filter { mark in
            let task = items[mark.taskID]
            if openOnly, task?.isDone != false { return false }
            return term.isEmpty || mark.nextAction.localizedCaseInsensitiveContains(term)
                || task?.title.localizedCaseInsensitiveContains(term) == true
                || task?.projectID.map(projects.contains) == true
        }
    }

    private func card(_ mark: TaskHandoff, task: WorkItem?) -> some View {
        Button { choose(mark.taskID) } label: {
            HStack(spacing: 13) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        if let task {
                            Text(task.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).help(task.title)
                            Spacer(minLength: 0)
                            InfoTag(task.progressLabel, color: task.isDone ? .good : .brand, dense: true).fixedSize()
                        } else { InfoTag("Missing task", symbol: "questionmark.circle", color: .amber) }
                    }
                    Text(mark.nextAction).font(.callout).lineLimit(2).help(mark.nextAction)
                    TagFlow(gap: 10) {
                        HandoffProjectTag(id: task?.projectID)
                        Text(mark.savedAt.formatted(.relative(presentation: .named))).font(.caption).frame(minHeight: 18)
                        if !mark.links.isEmpty {
                            Label(mark.links.count == 1 ? "1 link" : "\(mark.links.count) links", systemImage: "link").font(.caption).frame(minHeight: 18)
                        }
                        if let task, !mark.changes(in: task).isEmpty {
                            InfoTag("Task changed", symbol: "arrow.triangle.2.circlepath", color: .amber, dense: true)
                        }
                    }.foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.mutedInk).accessibilityHidden(true)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).panel(padding: 14)
        }.buttonStyle(.plain).multilineTextAlignment(.leading).accessibilityHint("Open this bookmark.")
    }
}

private struct HandoffTaskPicker: View {
    @EnvironmentObject private var model: Workspace
    let choose: (WorkItem) -> Void
    let back: () -> Void
    @State private var query = ""
    @FocusState private var focused: Bool
    @State private var highlight = 0
    @State private var limit = 80
    @State private var sorted: (UUID?, [WorkItem])?

    private var rows: [WorkItem] {
        guard let sorted, sorted.0 == model.stamp(WorkItem.self) else { return [] }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let projects = Set((!term.isEmpty && model.enabled(.projects) ? model.projects : []).filter {
            $0.name.localizedCaseInsensitiveContains(term)
        }.map(\.id))
        return Array(sorted.1.lazy.filter { task in
            term.isEmpty || task.title.localizedCaseInsensitiveContains(term)
                || task.tags.contains(where: { $0.localizedCaseInsensitiveContains(term) })
                || task.projectID.map(projects.contains) == true
        }.prefix(limit + 1))
    }

    var body: some View {
        let stamp = model.stamp(WorkItem.self)
        let tasks = rows
        let existing = Set(model.items(TaskHandoff.self).map(\.taskID))
        VStack(alignment: .leading, spacing: 13) {
            Text("Bookmark an open task").font(.system(size: 18, weight: .semibold))
            TextField(model.enabled(.projects) ? "Find by task, tag or project" : "Find by task or tag", text: $query)
                .focused($focused)
                .onKeyPress(.upArrow) { highlight = max(0, highlight - 1); return .handled }
                .onKeyPress(.downArrow) {
                    if tasks.count > limit && highlight == limit - 1 { limit += 80 }
                    highlight = max(0, min(tasks.count - 1, highlight + 1))
                    return .handled
                }
                .onChange(of: query) { limit = 80; highlight = 0 }
                .onSubmit {
                    let fresh = rows
                    if fresh.indices.contains(highlight) { choose(fresh[highlight]) }
                }
            if sorted == nil || sorted?.0 != stamp {
                ProgressView("Finding tasks").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tasks.isEmpty {
                EmptyPanel("No open tasks found", symbol: "checklist", message: "Try another search or add a task first.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(tasks.prefix(limit).enumerated()), id: \.element.id) { index, task in
                                Button { choose(task) } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: existing.contains(task.id) ? "bookmark.fill" : "circle")
                                            .foregroundStyle(existing.contains(task.id) ? Color.iris : .mutedInk)
                                        Text(task.title).fontWeight(.medium).lineLimit(1).help(task.title)
                                        HandoffProjectTag(id: task.projectID)
                                        Spacer(minLength: 0)
                                        if existing.contains(task.id) {
                                            InfoTag("Saved", color: .iris, dense: true).fixedSize()
                                        } else if let date = task.day {
                                            Text(date, format: .dateTime.month(.abbreviated).day())
                                                .font(.callout).foregroundStyle(.mutedInk).fixedSize()
                                        }
                                    }.padding(11).frame(maxWidth: .infinity)
                                        .background(highlight == index ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(index).accessibilityAddTraits(index == highlight ? .isSelected : [])
                            }
                            if tasks.count > limit { Button("Show more") { limit += 80 } }
                        }
                    }.onChange(of: highlight) { proxy.scrollTo(highlight) }
                    .onChange(of: query) { proxy.scrollTo(0, anchor: .top) }
                }
            }
            HStack {
                Text("Return opens the selected task.").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Back", action: back).keyboardShortcut(.cancelAction)
            }
        }.onAppear { focused = true }
            .task(id: stamp) {
                let tasks = model.tasks
                let open = await Task.detached(priority: .userInitiated) {
                    tasks.filter { !$0.isDone }.sorted(by: WorkItem.plannedOrder)
                }.value
                guard !Task.isCancelled, model.stamp(WorkItem.self) == stamp else { return }
                sorted = (stamp, open)
                highlight = 0
            }
    }
}
