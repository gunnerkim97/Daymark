import SwiftUI
import DaymarkCore

struct CommandPalette: View {
    struct Entry: Identifiable {
        let id: String
        let label: String
        let detail: String
        let symbol: String
        var hint: String? = nil
        var tag: String? = nil
        var hue: Color = .mutedInk
        let action: () -> Void
    }
    @EnvironmentObject var model: Workspace
    @State private var text = ""
    @State private var highlight = 0
    @FocusState private var focused: Bool
    @State private var scope: WorkspaceSearch.Kind?
    @State private var results = [WorkspaceSearch.Hit]()
    @State private var answered: Query?
    @State private var pendingReturn: Query?
    init(initial: String = "") { _text = State(initialValue: initial) }
    private struct Query: Hashable {
        let text: String
        let scope: WorkspaceSearch.Kind?
        let revision: Int
    }
    private var request: Query { Query(text: text.trimmingCharacters(in: .whitespacesAndNewlines), scope: scope, revision: model.revision) }
    private var waiting: Bool { !request.text.isEmpty && request != answered }
    var entries: [Entry] {
        var results: [Entry] = []
        func matches(_ value: String) -> Bool { scope == nil && (request.text.isEmpty || value.localizedCaseInsensitiveContains(request.text)) }
        for m in ModuleID.allCases where model.enabled(m) && matches(m.title) {
            results.append(Entry(id: m.id, label: m.title, detail: "Go to", symbol: m.symbol) { model.go(m) })
        }
        if model.enabled(.workspaceMap), !request.text.isEmpty, !matches("Map"),
           matches("Workspace map knowledge graph related records trace connections") {
            results.append(Entry(id: "openMap", label: "Workspace map", detail: "Workspace", symbol: ModuleID.workspaceMap.symbol) {
                model.go(.workspaceMap)
            })
        }
        if model.canSuggestTasks, matches("What fits? Find time opening free slot ready tasks") {
            results.append(Entry(id: "fit", label: "What fits?", detail: "⇧⌘F", symbol: "clock.badge.checkmark") {
                model.showFit()
            })
        }
        if matches("Daymark Guide help learn examples") {
            results.append(Entry(id: "guide", label: "Daymark Guide", detail: "⇧⌘/", symbol: "book") {
                model.modal = .guide
            })
        }
        if model.enabled(.library), matches("Recall cited passages quotes evidence sources") {
            results.append(Entry(id: "recall", label: "Recall passages", detail: "⇧⌘R", symbol: "text.quote") {
                model.modal = .recall("", project: model.enabled(.projects) ? model.activeProjectID : nil)
            })
        }
        if model.enabled(.library), matches("Decision log choices history revisions evidence") {
            results.append(Entry(id: "decisions", label: "Decision log", detail: "Library", symbol: "checkmark.seal") {
                model.openDecisions()
            })
        }
        if model.enabled(.library), matches("New decision record choice why") {
            results.append(Entry(id: "create-decision", label: "New decision", detail: "Library", symbol: "square.and.pencil") {
                model.modal = .decision(DecisionDraft())
            })
        }
        if model.enabled(.library), matches("New meeting note decisions actions") {
            results.append(Entry(id: "meeting", label: "New meeting note", detail: "⇧⌘M", symbol: "person.2") {
                model.modal = .meeting(MeetingDraft())
            })
        }
        if model.enabled(.tasks) {
            if matches("Dependency map prerequisites longest chain task links") {
                results.append(Entry(id: "taskMap", label: "Dependency map", detail: "Tasks", symbol: "point.3.connected.trianglepath.dotted") {
                    model.openTaskMap(project: model.activeProjectID)
                })
            }
            if matches("Manage saved views filters") {
                results.append(Entry(id: "views", label: "Manage saved views", detail: "Tasks", symbol: "rectangle.stack") {
                    model.modal = .views
                })
            }
            for rule in model.taskViews + TaskViewRule.starters where request.text.isEmpty && matches(rule.name) {
                results.append(Entry(id: "view-" + rule.id.uuidString, label: rule.name, detail: "Task view", symbol: rule.taskViewSymbol) {
                    model.go(.tasks, id: rule.id)
                })
            }
            if matches("Add a list of tasks paste checklist") {
                results.append(Entry(id: "batch", label: "Add a list of tasks", detail: "⇧⌘L", symbol: "text.badge.plus") {
                    model.modal = .batch(model.activeProjectID, "")
                })
            }
            if matches("Triage tasks inbox overdue") {
                results.append(Entry(id: "triage", label: "Triage tasks", detail: "⇧⌘I", symbol: "tray") { model.modal = .triage(model.activeProjectID) })
            }
            if matches("Task templates reuse") {
                results.append(Entry(id: "templates", label: "Task templates", detail: "⇧⌘T", symbol: "square.on.square") { model.modal = .templates([], model.activeProjectID) })
            }

        }
        if model.enabled(.tasks) || model.enabled(.projects) {
            if matches("New project") {
                results.append(Entry(id: "newProject", label: "New project", detail: "⇧⌘N", symbol: "folder.badge.plus") {
                    model.modal = .project(Project(name: ""))
                })
            }
        }
        if model.enabled(.tasks), model.enabled(.projects), matches("Plan from outline") || matches("New project plan") {
            results.append(Entry(id: "outline", label: "Plan from outline", detail: "Projects", symbol: "list.bullet.indent") {
                model.modal = .projectPlan(nil)
            })
        }
        if model.enabled(.agents) && !text.isEmpty {
            if matches("Delegate to team") {
                results.append(Entry(id: "team", label: "Delegate to team", detail: "Agents", symbol: "person.2") { model.modal = .team(nil) })
            }
        }
        if !waiting && !request.text.isEmpty {
            results.append(contentsOf: self.results.map(record))
        }
        if !waiting && model.enabled(.tasks), scope == nil || scope == .task {
            results.append(Entry(id: "new", label: request.text.isEmpty ? "New task" : "Create “"+request.text+"”", detail: "Task", symbol: "plus") {
                if request.text.isEmpty { model.modal = .capture }
                else { model.modal = .selection(request.text) }
            })
        }
        return results
    }

    private func record(_ hit: WorkspaceSearch.Hit) -> Entry {
        let kind = hit.kind
        let image = kind == .task && hit.done ? "checkmark.circle.fill" : kind.image
        return Entry(id: kind.rawValue + hit.id.uuidString, label: hit.title,
                     detail: kind.name, symbol: image, hint: hit.detail, tag: hit.tag, hue: kind.tint) {
            if kind == .milestone {
                model.go(.projects, id: hit.projectID, date: hit.day)
            } else if let destination = DaymarkLink.Kind(rawValue: kind.rawValue) {
                model.modal = nil
                do { try model.open(.record(destination, hit.id)) }
                catch { model.report(error) }
            }
        }
    }

    private func find(_ query: Query) async {
        guard !query.text.isEmpty else { results = []; answered = query; return }
        do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
        guard !Task.isCancelled && query == request else { return }
        func includes(_ kind: WorkspaceSearch.Kind) -> Bool {
            (query.scope == nil || query.scope == kind) && kind.available(in: model)
        }
        let data = WorkspaceSearch(
            tasks: includes(.task) ? model.tasks : [],
            notes: includes(.note) ? model.items(Note.self) : [],
            projects: includes(.project) || includes(.milestone) || includes(.task) ? model.projects : [],
            questions: includes(.question) ? model.items(ResearchQuestion.self) : [],
            routines: includes(.routine) ? model.items(Routine.self) : [],
            runs: includes(.run) ? model.items(AgentRun.self) : [],
            views: includes(.view) ? model.taskViews + TaskViewRule.starters : []
        )
        let worker = Task.detached(priority: .userInitiated) { data.matches(query.text, only: query.scope) }
        let matches = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard query == request, !Task.isCancelled else { return }
        results = matches.filter { $0.kind.available(in: model) }
        answered = query
        if pendingReturn == query {
            pendingReturn = nil
            let fresh = entries
            if fresh.indices.contains(highlight) { fresh[highlight].action() }
        }
    }

    var body: some View {
        let list = entries
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                TextField("Search tasks, notes, projects and pages", text: $text)
                    .focused($focused).textFieldStyle(.plain).font(.system(size: 17))
                    .onSubmit {
                        if waiting { pendingReturn = request }
                        else {
                            let current = entries
                            if current.indices.contains(highlight) { current[highlight].action() }
                        }
                    }
                    .onChange(of: request) { _, current in
                        highlight = 0
                        if pendingReturn != current { pendingReturn = nil }
                    }
                    .onKeyPress(.upArrow) { highlight = max(0, highlight - 1); return .handled }
                    .onKeyPress(.downArrow) { highlight = max(0, min(list.count - 1, highlight + 1)); return .handled }
                if waiting { ProgressView().controlSize(.small) }
                Menu {
                    Button("Everything") { scope = nil }
                    Divider()
                    ForEach(WorkspaceSearch.Kind.allCases.filter { $0.available(in: model) }, id: \.self) { kind in
                        Button(kind.name, systemImage: kind.image) { scope = kind }
                    }
                } label: {
                    Label(scope?.name ?? "All", systemImage: scope?.image ?? "line.3.horizontal.decrease.circle")
                }.fixedSize().help("Limit results to one kind of item")
                Button("Esc") { model.modal = nil }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 8)
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    if list.isEmpty && !waiting { EmptyPanel("No results", symbol: "magnifyingglass", message: "Try a different search.") }
                    LazyVStack(spacing: 3) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                            Button(action: entry.action) {
                                HStack(spacing: 12) {
                                    Image(systemName: entry.symbol).foregroundStyle(entry.hue).frame(width: 19)
                                    VStack(alignment: .leading, spacing: 3) {
                                        marked(entry.label).lineLimit(1)
                                        if let hint = entry.hint, !hint.isEmpty {
                                            marked(hint).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 6)
                                    if let tag = entry.tag {
                                        InfoTag(tag, symbol: "number", color: .tide, dense: true).frame(maxWidth: 100, alignment: .trailing)
                                    }
                                    InfoTag(entry.detail, color: entry.hue, dense: true).fixedSize()
                                }.padding(.horizontal, 11).frame(height: entry.hint == nil ? 36 : 51)
                                    .background(index == highlight ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }.id(entry.id).buttonStyle(.plain).onHover { if $0 { highlight = index } }
                        }
                    }
                }.onChange(of: highlight) {
                    if list.indices.contains(highlight) { scroller.scrollTo(list[highlight].id) }
                }.onChange(of: list.first?.id) {
                    if let first = list.first { scroller.scrollTo(first.id, anchor: .top) }
                }
            }.frame(height: 332)
        }.padding(18).frame(width: 570).onAppear { focused = true }
            .task(id: request) { await find(request) }
    }

    private func marked(_ value: String) -> Text {
        var highlighted = AttributedString(value)
        for token in WorkspaceSearch.tokens(request.text) where !token.hasPrefix("#") {
            if let part = highlighted.range(of: token, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) {
                highlighted[part].inlinePresentationIntent = .stronglyEmphasized
                highlighted[part].foregroundColor = Color.brand
            }
        }
        return Text(highlighted)
    }
}

struct ShortcutSheet: View {
    @Environment(\.dismiss) var dismiss
    let shortcuts = [
        ("Capture a task","⌘ N"),("Search and jump","⌘ K"),("Open Settings","⌘ ,"),
        ("New meeting note","⇧ ⌘ M"),("Add a list of tasks","⇧ ⌘ L"),("Triage tasks","⇧ ⌘ I"),("Task templates","⇧ ⌘ T"),("What fits?","⇧ ⌘ F"),
        ("Go back","⌘ ["),("Go to a page","⌘ 1 – 9"),("Show or hide the sidebar","⌃ ⌘ S"),
        ("Recall passages","⇧ ⌘ R"),("Daymark Guide","⇧ ⌘ /"),("Undo the last offered change","⌘ Z"),("Close a sheet","Esc")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Keyboard shortcuts").font(.title2.bold())
            ForEach(shortcuts, id: \.0) { pair in
                HStack { Text(pair.0); Spacer(); Text(pair.1).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary) }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 425)
    }
}

private extension WorkspaceSearch.Kind {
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
        model.enabled(module) || (self == .project && model.enabled(.tasks))
    }
}
