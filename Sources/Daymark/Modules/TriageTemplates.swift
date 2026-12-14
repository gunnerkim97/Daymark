import SwiftUI
import DaymarkCore

/// Drafts stay in memory until a template is saved or its preview is applied.
struct TriageTemplates: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    var seed: [WorkItem] = []
    var projectID: UUID? = nil

    private enum Page { case gallery, capture, edit, preview }
    @State private var page = Page.gallery
    @State private var initial = TriageTemplate(name: "", rows: [])
    @State private var saved: TriageTemplate?
    @State private var justSaved: UUID?
    @State private var started = false
    private var templates: [TriageTemplate] {
        model.items(TriageTemplate.self).sorted { lhs, rhs in
            if lhs.id == rhs.id { return false }
            if lhs.id == justSaved { return true }
            if rhs.id == justSaved { return false }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    var body: some View {
        Group {
            switch page {
            case .gallery:
                gallery
            case .capture:
                TemplateCapture(cancel: { page = .gallery }, capture: capture)
            case .edit, .preview:
                TriageTemplateEditor(initial: initial, saved: saved, applying: page == .preview,
                                     projectID: projectID, back: { id in
                    justSaved = id
                    page = .gallery
                }, finish: finish)
            }
        }
        .padding(22).frame(width: 554, height: 484).background(.canvas)
        .onAppear {
            guard !started else { return }
            started = true
            if !seed.isEmpty {
                let project = projectID.flatMap { model.item(Project.self, id: $0) }
                capture(seed.count == 1 ? seed[0].title : (project?.name ?? ""), seed)
            }
        }
    }

    private var gallery: some View {
        let plans = templates
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Task templates").font(.title2.weight(.semibold)).foregroundStyle(.ink)
                Spacer()
                Button { page = .capture } label: { Label("Capture", systemImage: "square.on.square") }
                    .help("Start from an existing task or project (C)").keyboardShortcut("c", modifiers: [])
                Button { newTemplate() } label: { Label("New", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).keyboardShortcut("n", modifiers: []).help("New template (N)")
            }
            if plans.isEmpty {
                VStack(spacing: 20) {
                    Text("Choose a start date each time you reuse a plan.")
                        .foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading)
                    option("From a task or project", detail: "Reuse steps, estimates, tags and the days between tasks.",
                           icon: "square.on.square", color: .brand) { page = .capture }
                    option("Start with a blank plan", detail: "Add a single checklist or a sequence of tasks.",
                           icon: "square.and.pencil", color: .tide) { newTemplate() }
                    Spacer(minLength: 0)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(plans) { template in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(template.name).font(.headline).foregroundStyle(.ink).lineLimit(2)
                                    HStack(spacing: 6) {
                                        InfoTag(template.rows.count == 1 ? "1 task" : "\(template.rows.count) tasks",
                                                    symbol: "list.bullet", color: .brand)
                                        InfoTag(Display.minutes(template.rows.reduce(0) { $0 + $1.duration }),
                                                    symbol: "timer", color: .mutedInk)
                                        if template.id == justSaved {
                                            InfoTag("Saved", symbol: "checkmark", color: .good)
                                        }
                                    }
                                }
                                Spacer()
                                IconButton("Edit \(template.name)", "pencil") { open(template, apply: false) }
                                Button("Use") { open(template, apply: true) }
                                    .accessibilityLabel("Preview \(template.name)")
                                    .keyboardShortcut(template.id == plans.first?.id ? .defaultAction : nil)
                            }.panel(padding: 14)
                        }
                    }
                }
            }
            HStack {
                Label("Preview and edit each copy before creating tasks.", systemImage: "eye")
                    .font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    private func option(_ title: String, detail: String, icon: String, color: Color,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title2).foregroundStyle(color).frame(width: 42, height: 42)
                    .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(.ink)
                    Text(detail).font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
            }.panel().contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func newTemplate() { capture("", []) }

    private func capture(_ name: String, _ tasks: [WorkItem]) {
        initial = TriageTemplate(name: name, tasks: tasks)
        saved = nil
        page = .edit
    }

    private func open(_ template: TriageTemplate, apply: Bool) {
        initial = template
        saved = template
        page = apply ? .preview : .edit
    }

    private func finish(_ result: Triage.Creation) {
        let count = result.tasks.count
        dismiss()
        let workspace = model
        workspace.toast(count == 1 ? "Created 1 task" : "Created \(count) tasks") { [weak workspace] in
            workspace?.write { db in try Triage(database: db).undo(result) }
        }
    }
}

private struct TemplateCapture: View {
    @EnvironmentObject private var model: Workspace
    let cancel: () -> Void
    let capture: (String, [WorkItem]) -> Void
    @State private var byProject = false
    @State private var includeDone = false
    @State private var search = ""
    @FocusState private var isSearching: Bool

    private struct Choice: Identifiable {
        let id: UUID
        let title: String
        let tasks: [WorkItem]
        let project: Project?
    }

    private var choices: [Choice] {
        let projects = model.projects
        let active = model.tasks.filter { includeDone || !$0.isDone }.sorted(by: WorkItem.plannedOrder)
        let needle = search.trimmingCharacters(in: .whitespaces)
        if byProject {
            let groups = Dictionary(grouping: active, by: \.projectID)
            return projects.compactMap { project in
                guard needle.isEmpty || project.name.localizedCaseInsensitiveContains(needle),
                      let tasks = groups[project.id] else { return nil }
                return Choice(id: project.id, title: project.name, tasks: tasks, project: project)
            }
        }
        let indexed = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        return active.compactMap { item in
            guard needle.isEmpty || item.title.localizedCaseInsensitiveContains(needle) else { return nil }
            return Choice(id: item.id, title: item.title, tasks: [item], project: item.projectID.flatMap { indexed[$0] })
        }
    }

    var body: some View {
        let results = choices
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Capture a template").font(.title2.weight(.semibold))
                Spacer()
                Picker("Source", selection: $byProject) {
                    Text("Task").tag(false)
                    Text("Project").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 170)
                    .onChange(of: byProject) { _, _ in search = "" }
            }
            HStack(spacing: 14) {
                TextField(byProject ? "Find project" : "Find task", text: $search)
                    .textFieldStyle(.roundedBorder).focused($isSearching)
                    .onSubmit { if let first = results.first { capture(first.title, first.tasks) } }
                Toggle("Include completed", isOn: $includeDone)
            }
            if results.isEmpty {
                EmptyPanel(byProject ? "No matching projects with tasks" : "No matching tasks",
                           symbol: "magnifyingglass", message: "Try a different search or include completed tasks.").panel()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(results) { choice in
                            Button { capture(choice.title, choice.tasks) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: byProject ? "folder" : "checklist").foregroundStyle(.brand)
                                    Text(choice.title).fontWeight(.medium).lineLimit(2).foregroundStyle(.ink)
                                    Spacer()
                                    if byProject {
                                        InfoTag(choice.tasks.count == 1 ? "1 task" : "\(choice.tasks.count) tasks",
                                                    symbol: "list.bullet", color: .brand)
                                    } else if let project = choice.project {
                                        InfoTag(project.name, symbol: "folder", color: .project(project.tint))
                                            .frame(maxWidth: 150, alignment: .trailing)
                                    }
                                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                                }.panel(padding: 12).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(spacing: 20) {
                Button("Back", action: cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Text("Copies start unchecked, without times, reminders or repeats.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
        }.onAppear { isSearching = true }
    }
}
