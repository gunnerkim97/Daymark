import SwiftUI
import DaymarkCore

struct TriageTemplateEditor: View {
    @EnvironmentObject private var model: Workspace
    let initial: TriageTemplate
    let saved: TriageTemplate?
    let applying: Bool
    let projectID: UUID?
    let back: (UUID?) -> Void
    let finish: (Triage.Creation) -> Void

    private enum Target: Hashable { case none, project(UUID), new }
    @State private var target = Target.none
    @State private var projectName = ""
    @State private var draft = TriageTemplate(name: "", rows: [])
    @State private var start = Date()
    @State private var editing: TriageRow?
    @State private var initialized = false
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    @State private var issue: String?
    @State private var removed: (Int, TriageRow)?
    @FocusState private var nameFocused: Bool
    private var service: Triage { Triage(database: model.db) }
    private var projects: [Project] { model.projects.filter { !$0.archived } }
    private var canAdd: Bool { draft.rows.count < TriageTemplate.maxRows }
    private var missingDetails: Bool {
        draft.rows.isEmpty || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            (target == .new && projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        Group {
            if let editing {
                TemplateRowEditor(row: editing, start: applying ? start : nil, cancel: {
                    self.editing = nil
                }, commit: update)
            } else {
                content
            }
        }.onAppear {
            guard !initialized else { return }
            initialized = true
            draft = initial
            if let projectID, projects.contains(where: { $0.id == projectID }) { target = .project(projectID) }
            nameFocused = !applying && initial.name.isEmpty
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(applying ? "Preview tasks" : (saved == nil ? "New template" : "Edit template"))
                    .font(.title2.weight(.semibold)).foregroundStyle(.ink)
                if applying {
                    InfoTag(draft.name, symbol: "square.on.square").frame(maxWidth: 154, alignment: .leading)
                }
                Spacer()
                if !draft.rows.isEmpty {
                    InfoTag(Display.minutes(draft.rows.reduce(0) { $0 + $1.duration }), symbol: "timer", color: .tide)
                }
                Button { editing = TriageRow("") } label: { Label("Add task", systemImage: "plus") }
                    .keyboardShortcut("=", modifiers: .command).disabled(!canAdd)
                    .help("Add task (⌘=)")
            }
            if applying {
                destination
            } else {
                TextField("Template name", text: $draft.name).textFieldStyle(.roundedBorder).focused($nameFocused)
                Text("Day 0 is the start date. Select a task to edit its details.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            if draft.rows.isEmpty {
                EmptyPanel("Add the first task", symbol: "checklist",
                           message: "Each task can include its own steps, estimate, tags and dates.").panel()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(draft.rows.enumerated()), id: \.element.id) { index, row in
                            taskRow(row, index: index)
                        }
                    }
                }
            }
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.coral).lineLimit(3)
            } else if let (index, row) = removed, canAdd {
                HStack {
                    Text("Removed \(row.title)").lineLimit(1)
                    Spacer()
                    Button("Restore") {
                        draft.rows.insert(row, at: min(index, draft.rows.count))
                        removed = nil
                    }
                }.font(.callout)
            }
            HStack(spacing: 10) {
                Button("Back") {
                    if draft == initial { back(nil) } else { confirmingDiscard = true }
                }.keyboardShortcut(.cancelAction)
                Spacer()
                if applying {
                    Text("Changes apply to this copy only.").font(.callout).foregroundStyle(.mutedInk)
                } else if saved != nil {
                    IconButton("Delete template", "trash") { confirmingDelete = true }
                    if issue != nil { Button("Save as copy") { save(copy: true) } }
                }
                Button(applying ? createLabel : "Save template") { save() }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                    .disabled(missingDetails)
                    .help(applying ? "Create tasks (⌘Return)" : "Save template (⌘Return)")
            }
        }
        .alert("Delete this template?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                guard let saved else { return }
                do {
                    try service.deleteTemplate(saved)
                    model.reload()
                    back(nil)
                } catch { report(error) }
            }
        } message: { Text("Existing tasks will stay in your workspace.") }
        .alert("Discard your changes?", isPresented: $confirmingDiscard) {
            Button("Keep editing", role: .cancel) {}
            Button("Discard", role: .destructive) { back(nil) }
        }
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                DatePicker("Start", selection: $start, displayedComponents: .date).datePickerStyle(.field)
                Picker("Project", selection: $target) {
                    Text("No project").tag(Target.none)
                    Text("New project…").tag(Target.new)
                    ForEach(projects) { project in Text(project.name).tag(Target.project(project.id)) }
                }.lineLimit(1).frame(maxWidth: .infinity)
            }
            if target == .new {
                TextField("New project name", text: $projectName).textFieldStyle(.roundedBorder)
            }
        }
    }

    private var createLabel: String {
        draft.rows.count == 1 ? "Create 1 task" : "Create \(draft.rows.count) tasks"
    }

    private func taskRow(_ row: TriageRow, index: Int) -> some View {
        let invalid = (try? row.validated()) == nil
        return HStack(alignment: .top, spacing: 10) {
            Button { editing = row } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(row.title).font(.headline).foregroundStyle(.ink).lineLimit(2)
                        Spacer()
                        Text(Display.minutes(row.duration)).font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                    }
                    TagFlow {
                        InfoTag(offsetLabel(row, row.dayOffset), symbol: row.dayOffset == nil ? "tray" : "calendar")
                        if let deadline = row.deadlineOffset {
                            InfoTag(applying ? "Due \(offsetLabel(row, deadline))" : "Due on day \(deadline)",
                                    symbol: "flag", color: .amber)
                        }
                        if !row.steps.isEmpty {
                            InfoTag(row.steps.count == 1 ? "1 step" : "\(row.steps.count) steps", symbol: "checklist", color: .tide)
                        }
                        if invalid { InfoTag("Check details", symbol: "exclamationmark.triangle", color: .coral) }
                        tags(row.tags)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Edit task details").accessibilityHint("Edit task details")
            Menu {
                Button("Edit") { editing = row }
                Button("Move up") { draft.rows.swapAt(index, index - 1) }.disabled(index == 0)
                Button("Move down") { draft.rows.swapAt(index, index + 1) }.disabled(index + 1 == draft.rows.count)
                Divider()
                Button("Remove", role: .destructive) {
                    removed = (index, draft.rows.remove(at: index))
                    issue = nil
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Actions for \(row.title)")
        }.panel(padding: 12)
    }

    @ViewBuilder private func tags(_ tags: [String]) -> some View {
        ForEach(Array(tags.prefix(3).enumerated()), id: \.offset) { _, tag in
            InfoTag(tag, symbol: "tag", color: .iris)
        }
        if tags.count > 3 { InfoTag("+\(tags.count - 3)", color: .mutedInk) }
    }

    private func offsetLabel(_ row: TriageRow, _ offset: Int?) -> String {
        guard let offset else { return "Inbox" }
        if applying, let day = row.date(for: offset, from: start) {
            return day.formatted(date: .abbreviated, time: .omitted)
        }
        return "Day \(offset)"
    }

    private func update(_ row: TriageRow) {
        if let index = draft.rows.firstIndex(where: { $0.id == row.id }) {
            draft.rows[index] = row
        } else {
            draft.rows.append(row)
        }
        issue = nil
        editing = nil
    }

    private func save(copy: Bool = false) {
        do {
            if applying {
                let destination: Triage.Destination
                switch target {
                case .none: destination = .unassigned
                case .project(let id): destination = .existing(id)
                case .new: destination = .newProject(projectName)
                }
                let result = try service.create(draft, start: start, destination: destination)
                model.reload()
                finish(result)
            } else {
                var value = draft
                if copy { value.id = UUID() }
                let result = try service.saveTemplate(value, replacing: copy ? nil : saved)
                model.reload()
                back(result.id)
            }
        } catch { report(error) }
    }

    private func report(_ error: Error) {
        model.reload()
        issue = error.localizedDescription
    }
}
