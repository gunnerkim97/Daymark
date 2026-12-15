import SwiftUI

struct PocketProjects: View {
    @EnvironmentObject private var store: PocketStore
    @State private var creating = false
    @State private var search = ""

    var body: some View {
        let groups = Dictionary(grouping: store.tasks, by: \.projectID)
        let matches = store.projects.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.details.localizedCaseInsensitiveContains(search)
        }
        List {
            if matches.isEmpty {
                ContentUnavailableView {
                    Label(search.isEmpty ? "No projects yet" : "No matching projects", systemImage: "folder")
                } actions: {
                    if search.isEmpty {
                        Button("New project") { creating = true }.buttonStyle(.bordered)
                    } else {
                        Button("Clear search") { search = "" }
                    }
                }
            }
            ForEach([false, true], id: \.self) { archived in
                let projects = matches.filter { $0.archived == archived }
                if !projects.isEmpty {
                    Section(archived ? "Archived" : "Active") {
                        ForEach(projects) { project in
                            NavigationLink {
                                PocketProjectDetail(id: project.id)
                            } label: {
                                ProjectSummary(project: project, tasks: groups[project.id] ?? [])
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Projects").searchable(text: $search, prompt: "Project name or details")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New project", systemImage: "plus") { creating = true }
            }
        }
        .sheet(isPresented: $creating) { ProjectForm() }
    }
}

private struct ProjectSummary: View {
    let project: Project
    let tasks: [WorkItem]
    var expanded = false

    var body: some View {
        let completed = tasks.lazy.filter(\.isDone).count
        let tint = ScheduleStyle.color(project.tint)
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: project.archived ? "archivebox.fill" : "folder.fill")
                .font(.title3).foregroundStyle(tint)
                .frame(width: 42, height: 42).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(project.name).font(expanded ? .title2.bold() : .headline).lineLimit(expanded ? nil : 2)
                if !project.details.isEmpty {
                    Text(project.details).font(.subheadline).foregroundStyle(.secondary).lineLimit(expanded ? nil : 2)
                }
                if tasks.isEmpty {
                    Text("No tasks").foregroundStyle(.secondary).font(.caption)
                } else {
                    ProgressView(value: Double(completed), total: Double(tasks.count)).tint(tint)
                        .accessibilityLabel("Task completion")
                    Text("\(completed) of \(tasks.count) complete").font(.caption.weight(.medium))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .padding(.vertical, 9)
    }
}

struct PocketProjectDetail: View {
    @EnvironmentObject private var store: PocketStore
    let id: UUID
    @State private var editing: Project?
    @State private var draft: ScheduleDraft?

    var body: some View {
        if let project = store.projects.first(where: { $0.id == id }) {
            let tasks = store.tasks.filter { $0.projectID == id }
            let ids = Set(tasks.map(\.id))
            let notes = store.notes.filter { !ids.isDisjoint(with: $0.relatedTaskIDs) }
            List {
                ProjectSummary(project: project, tasks: tasks, expanded: true)
                if let milestones = project.milestones, !milestones.isEmpty {
                    Section("Milestones") {
                        ForEach(milestones.sorted(by: { $0.day < $1.day })) { milestone in
                            Button { toggle(milestone, in: project) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: milestone.isDone ? "checkmark.diamond.fill" : "diamond")
                                        .foregroundStyle(ScheduleStyle.color(project.tint))
                                    Text(milestone.title).strikethrough(milestone.isDone)
                                    Spacer()
                                    Text(milestone.day, format: .dateTime.month(.abbreviated).day())
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }.frame(minHeight: 36)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(milestone.isDone ? "Reopens milestone" : "Completes milestone")
                        }
                    }
                }
                Section("Open tasks") {
                    ForEach(tasks.filter { !$0.isDone }) { item in
                        ScheduleTaskRow(task: item) { draft = ScheduleDraft(item) }
                    }
                    Button("Add task", systemImage: "plus.circle.fill") { draft = ScheduleDraft(project: id) }
                }
                if !notes.isEmpty {
                    Section("Linked notes") {
                        ForEach(notes) { note in
                            NavigationLink {
                                PocketNoteDetail(id: note.id)
                            } label: {
                                Label {
                                    Text(note.title).lineLimit(2)
                                } icon: {
                                    Image(systemName: "doc.text").foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                let done = tasks.filter(\.isDone)
                if !done.isEmpty {
                    Section("Completed") {
                        ForEach(done) { item in
                            ScheduleTaskRow(task: item) { draft = ScheduleDraft(item) }
                        }
                    }
                }
            }
            .navigationTitle(project.archived ? "Archived project" : "Project").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = project } }
            }
            .sheet(item: $editing) { ProjectForm(project: $0) }
            .sheet(item: $draft) { $0.editor }
        } else {
            ContentUnavailableView("Project unavailable", systemImage: "folder")
        }
    }

    private func toggle(_ milestone: RoadmapMilestone, in project: Project) {
        guard let index = project.milestones?.firstIndex(where: { $0.id == milestone.id }) else { return }
        var updated = project
        updated.milestones?[index].completedAt = milestone.isDone ? nil : Date()
        store.attempt { try store.saveProject(updated, replacing: project) }
    }
}

private struct ProjectForm: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    let original: Project?
    @State private var initial: Project
    @State private var item: Project
    @State private var error: String?
    @State private var discarding = false
    @FocusState private var titleFocused: Bool

    init(project: Project? = nil) {
        var fresh = Project(name: "")
        fresh.tint = "teal"
        let value = project ?? fresh
        _initial = State(initialValue: value)
        original = project
        _item = State(initialValue: value)
    }

    private var milestones: Binding<[RoadmapMilestone]> {
        Binding(get: { item.milestones ?? [] }, set: { item.milestones = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Project name", text: $item.name).font(.title3.weight(.medium)).focused($titleFocused)
                    TextField("Details", text: $item.details, axis: .vertical).lineLimit(2...8)
                }
                Section("Color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 38), spacing: 4)]) {
                        ForEach(ScheduleStyle.colors, id: \.self) { name in
                            Button { item.tint = name } label: {
                                ZStack {
                                    Circle().fill(ScheduleStyle.color(name)).frame(width: 32, height: 32)
                                    if item.tint == name { Image(systemName: "checkmark").foregroundStyle(.white).bold() }
                                }.frame(minWidth: 38, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel(name.capitalized)
                            .accessibilityAddTraits(item.tint == name ? .isSelected : [])
                        }
                    }
                }
                Section("Milestones") {
                    ForEach(milestones) { $milestone in
                        VStack {
                            TextField("Milestone title", text: $milestone.title, axis: .vertical)
                            DatePicker("Target", selection: $milestone.day, displayedComponents: .date)
                        }
                    }.onDelete { item.milestones?.remove(atOffsets: $0) }
                    Button("Add milestone", systemImage: "plus.circle") {
                        milestones.wrappedValue.append(RoadmapMilestone(title: "", day: store.now))
                    }
                }
                if original != nil {
                    Section {
                        Toggle("Archived", isOn: $item.archived)
                    } footer: {
                        Text("Archived projects keep their tasks and notes.")
                    }
                }
            }
            .navigationTitle(original == nil ? "New project" : "Edit project").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if item != initial { discarding = true } else { dismiss() } }
                        .confirmationDialog("Discard changes?", isPresented: $discarding, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        do { try store.saveProject(item, replacing: original); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                    .disabled(item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { titleFocused = original == nil }
            .alert("Couldn’t save project", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(item != initial)
    }
}
