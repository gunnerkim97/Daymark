import SwiftUI
import DaymarkCore

private enum TaskViewProject: Hashable {
    case any, unassigned, project(UUID)
}

struct TaskViewEditor: View {
    @EnvironmentObject private var model: Workspace
    let draft: TaskViewDraft
    let cancel: () -> Void
    let open: (TaskViewRule) -> Void
    @State private var rule: TaskViewRule
    @State private var minutes: String
    @State private var pending = ""
    @State private var problem: String?
    @State private var suggestions = [String]()
    @FocusState private var focusName: Bool

    init(draft: TaskViewDraft, cancel: @escaping () -> Void, open: @escaping (TaskViewRule) -> Void) {
        self.draft = draft
        self.cancel = cancel
        self.open = open
        _rule = State(initialValue: draft.value)
        _minutes = State(initialValue: draft.value.maxMinutes.map(String.init) ?? "")
    }

    private var effective: TaskViewRule {
        var value = rule
        let limit = minutes.trimmingCharacters(in: .whitespaces)
        value.maxMinutes = limit.isEmpty ? nil : Int(limit) ?? 0
        value.tags = TagInput.includingDraft(rule.tags, pending)
        return value
    }

    private var stale: Bool {
        guard let original = draft.original else { return false }
        return model.taskView(id: original.id) != original
    }

    var body: some View {
        let value = effective
        let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = value.issue(projects: model.projects) != nil || name.isEmpty || name.count > 120
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Text(draft.original == nil ? "New view" : "Edit view").font(.title2.weight(.semibold))
                Spacer()
                Toggle(isOn: $rule.pinned) { Label("Pin to sidebar", systemImage: rule.pinned ? "pin.fill" : "pin") }
                    .toggleStyle(.button).help("Keep a shortcut with its live count in the sidebar")
            }
            HStack(alignment: .top, spacing: 12) {
                filters.frame(width: 308)
                TaskViewPreview(rule: value, problem: problem ?? (stale ? "This view changed elsewhere. Save a copy with a new name to keep your edits." : nil))
            }.frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 10) {
                Button("Reset filters") { reset() }.buttonStyle(.plain).foregroundStyle(.brand)
                Spacer(minLength: 0)
                if draft.original != nil {
                    Button("Save a copy") { save(copy: true) }.disabled(invalid)
                }
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save and open") { save(copy: false) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(invalid || stale).help("Save and open this view (⌘Return)")
            }
        }
        .onAppear { focusName = true }
        .task(id: model.revision) {
            let tasks = model.tasks
            let available = await Task.detached(priority: .utility) {
                var seen = Set<String>()
                return tasks.flatMap(\.tags).filter { seen.insert($0.lowercased()).inserted }
            }.value
            if !Task.isCancelled { suggestions = available }
        }
        .onChange(of: value) { problem = nil }
        .interactiveDismissDisabled(value != draft.value)
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("View name", text: $rule.name).textFieldStyle(.roundedBorder)
                .focused($focusName).accessibilityLabel("View name")
            HStack(spacing: 8) {
                caption("State")
                Spacer(minLength: 1)
                Picker("Task state", selection: $rule.state) {
                    Text("Open").tag(TaskViewState.open)
                    Text("To do").tag(TaskViewState.todo)
                    Text("In progress").tag(TaskViewState.doing)
                    Text("On hold").tag(TaskViewState.hold)
                    Text("Ready").tag(TaskViewState.ready)
                    Text("Waiting").tag(TaskViewState.waiting)
                    Text("Repeating").tag(TaskViewState.repeating)
                    Text("Done").tag(TaskViewState.done)
                    Text("All").tag(TaskViewState.all)
                }.labelsHidden().frame(width: 175)
                    .onChange(of: rule.state) { if rule.state == .done { rule.overdue = false } }
            }
            HStack(spacing: 16) {
                Toggle("Today list", isOn: $rule.todayList)
                    .help("Tasks planned today plus open tasks due today")
                Toggle("Overdue", isOn: $rule.overdue).disabled(rule.state == .done)
                    .help("Open tasks with a past planned day or deadline")
            }
            Divider()
            HStack(spacing: 10) {
                datePicker("Planned day", selected: $rule.planned)
                datePicker("Deadline", selected: $rule.due, deadline: true)
            }
            HStack(spacing: 8) {
                caption("Project")
                Spacer(minLength: 0)
                projectPicker.frame(maxWidth: 217, alignment: .trailing)
            }
            HStack(spacing: 10) {
                field("Max minutes") {
                    HStack(spacing: 5) {
                        TextField("Any", text: $minutes)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Maximum task length in minutes")
                            .help("1 to 1,440 minutes. Leave blank for any length.")
                        Menu {
                            Button("Any length") { minutes = "" }
                            Divider()
                            ForEach([5, 10, 15, 20, 30, 45, 60, 90, 120], id: \.self) { length in
                                Button(Display.minutes(length)) { minutes = String(length) }
                            }
                        } label: {
                            Image(systemName: "timer")
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 25).accessibilityLabel("Common durations")
                    }
                }
                field("Priority") {
                    Picker("Minimum priority", selection: $rule.minPriority) {
                        Text("Any").tag(0)
                        Text("Low+").tag(1)
                        Text("Medium+").tag(2)
                        Text("High").tag(3)
                    }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                    .help("Choose the lowest priority to include.")
                }
            }
            Divider()
            HStack(spacing: 12) {
                caption("Tags")
                Spacer(minLength: 0)
                Picker("Match tags", selection: $rule.tagMode) {
                    Text("Any").tag(TaskViewTagMode.any)
                    Text("All").tag(TaskViewTagMode.all)
                    Text("Exclude").tag(TaskViewTagMode.exclude)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
            }
            TagInput(tags: $rule.tags, pending: $pending, candidates: suggestions)
            TextField("Title, notes, steps or tags", text: $rule.text)
                .textFieldStyle(.roundedBorder).accessibilityLabel("Search within tasks")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(padding: 14)
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).fixedSize()
    }

    private func field<Body: View>(_ title: String, @ViewBuilder content: () -> Body) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func datePicker(_ name: String, selected: Binding<TaskViewDate>, deadline: Bool = false) -> some View {
        field(name) {
            Picker(name, selection: selected) {
                ForEach(TaskViewDate.allCases, id: \.self) { choice in
                    Text(choice.label(deadline: deadline)).tag(choice)
                }
            }.labelsHidden().help("Next 7 days includes today. Weeks follow your Mac’s calendar.")
        }
    }

    private var group: Binding<TaskViewProject> {
        Binding(get: {
            if let id = rule.projectID { return .project(id) }
            return rule.unassigned ? .unassigned : .any
        }, set: { choice in
            rule.unassigned = choice == .unassigned
            if case .project(let id) = choice { rule.projectID = id }
            else { rule.projectID = nil }
        })
    }

    private var projectPicker: some View {
        let projects = model.projects
        let grouped = Dictionary(grouping: projects, by: { $0.name.lowercased() })
        return Picker("Project", selection: group) {
            Text("All projects").tag(TaskViewProject.any)
            Text("No project").tag(TaskViewProject.unassigned)
            if let id = rule.projectID, !projects.contains(where: { $0.id == id }) {
                Text("Missing project").tag(TaskViewProject.project(id))
            }
            Divider()
            ForEach(projects) { project in
                let code = grouped[project.name.lowercased(), default: []].count > 1 ? " (\(project.id.uuidString.prefix(6)))" : ""
                let archived = project.archived ? " (archived)" : ""
                Text(project.name + code + archived).lineLimit(1).tag(TaskViewProject.project(project.id))
            }
        }.labelsHidden()
    }

    private func reset() {
        let blank = TaskViewRule()
        rule.state = blank.state
        rule.planned = .any
        rule.due = .any
        rule.overdue = false
        rule.todayList = false
        rule.unassigned = false
        rule.projectID = nil
        rule.minPriority = 0
        rule.tags = []
        rule.tagMode = .any
        rule.text = ""
        pending = ""
        minutes = ""
    }

    private func save(copy: Bool) {
        var input = effective
        if copy {
            let sameName = draft.original?.name.localizedCaseInsensitiveCompare(rule.name) == .orderedSame
            let name = sameName ? String(input.name.prefix(114)) + " copy" : input.name
            input = input.copy(named: name)
        }
        do {
            let stored = try TaskViewStore(database: model.db).save(input, replacing: copy ? nil : draft.original)
            model.reload()
            open(stored)
        } catch {
            model.reload()
            problem = error.localizedDescription
        }
    }
}

/// Debounce large workspace searches. A changed name or pin never reruns
/// the text query, and a stale preview cannot replace newer results.
private struct TaskViewPreview: View {
    @EnvironmentObject private var model: Workspace
    let rule: TaskViewRule
    let problem: String?
    @State private var result: Matches?
    @State private var expanding = false

    private struct Query: Equatable {
        let rule: TaskViewRule
        let revision: Int
        let today: Date
    }

    private struct Matches: Sendable {
        let count: Int
        let minutes: Int
        let sample: [WorkItem]

        init(_ rows: [WorkItem]) {
            count = rows.count
            minutes = rows.reduce(0) { $0 + ($1.isDone ? 0 : $1.duration) }
            sample = rows.sorted(by: WorkItem.plannedOrder)
        }
    }

    private var query: Query {
        var filter = rule
        filter.name = ""
        filter.pinned = false
        return Query(rule: filter, revision: model.revision, today: Calendar.current.startOfDay(for: model.now))
    }

    var body: some View {
        let error = problem ?? rule.issue(projects: model.projects) ?? (rule.name.count > 120 ? "Use a name up to 120 characters." : nil)
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Preview").font(.system(size: 15, weight: .semibold))
                Spacer()
                if let result, error == nil {
                    InfoTag(result.count == 1 ? "1 task" : "\(result.count) tasks", color: .brand)
                }
            }
            if let error {
                Label("Check this view", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.amber)
                Text(error).fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            } else if let result {
                if result.count == 0 {
                    Spacer()
                    EmptyPanel("No matches yet", symbol: "line.3.horizontal.decrease.circle",
                               message: "Adjust a filter or save this view for later.")
                    Spacer()
                } else {
                    if rule.state != .done {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Display.minutes(result.minutes)).font(.system(size: 23, weight: .semibold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            Text("remaining").font(.system(size: 12)).foregroundStyle(.mutedInk)
                        }
                    }
                    Divider()
                    let sampleCount = rule.due == .nextSeven || rule.planned == .nextSeven ? 3 : 4
                    let rows = result.sample.prefix(sampleCount)
                    ForEach(rows) { task in
                        sample(task)
                        if task.id != rows.last?.id { Divider() }
                    }
                    if result.count > sampleCount {
                        Button("Show all \(result.count) matches", systemImage: "chevron.down") { expanding = true }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                            .popover(isPresented: $expanding) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text("Matching tasks").font(.headline)
                                        Spacer()
                                        Button("Done") { expanding = false }.keyboardShortcut(.cancelAction)
                                    }
                                    ScrollView {
                                        LazyVStack(alignment: .leading, spacing: 11) {
                                            ForEach(result.sample) { task in
                                                sample(task, expanded: true)
                                                if task.id != result.sample.last?.id { Divider() }
                                            }
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }.padding(16).frame(width: 340, height: 360)
                            }
                    }
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if rule.due == .nextSeven || rule.planned == .nextSeven {
                Text("Next 7 days includes today.").foregroundStyle(.mutedInk).font(.caption)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(padding: 14)
        .task(id: query) {
            let tasks = model.tasks, projects = model.projects, now = model.now, current = rule
            if tasks.count >= 1_000 {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            }
            let next = await Task.detached(priority: .userInitiated) {
                Matches(current.filter(tasks, projects: projects, now: now))
            }.value
            if !Task.isCancelled { result = next }
        }
    }

    private func sample(_ task: WorkItem, expanded: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if rule.minPriority > 0 {
                    Image(systemName: "flag.fill").font(.system(size: 11)).foregroundStyle(task.priorityTint)
                        .accessibilityLabel(task.priorityName + " priority")
                }
                Text(highlight(task.title)).font(.system(size: 13, weight: .medium)).lineLimit(expanded ? 3 : 1)
                    .truncationMode(.middle).help(task.title)
            }
            TagFlow(gap: 4) {
                if task.isDone {
                    InfoTag("Done", symbol: "checkmark", color: .good, dense: true)
                } else {
                    InfoTag(Display.minutes(task.duration), symbol: "timer", color: .mutedInk, dense: true)
                }
                if let deadline = task.deadline, rule.due != .any || rule.overdue {
                    InfoTag(deadline.formatted(.dateTime.month().day()), symbol: "flag", color: .coral, dense: true)
                } else if let day = task.day {
                    InfoTag(day.formatted(.dateTime.month().day()), symbol: "calendar", dense: true)
                } else {
                    InfoTag("Inbox", symbol: "tray", color: .tide, dense: true)
                }
                if expanded {
                    ForEach(Array(task.tags.prefix(6).enumerated()), id: \.offset) { _, tag in
                        InfoTag(tag, symbol: "number", color: .tide, dense: true)
                    }
                }
            }
        }.accessibilityElement(children: .combine)
    }

    private func highlight(_ title: String) -> AttributedString {
        var label = AttributedString(title)
        let term = rule.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty, let range = label.range(of: term, options: .caseInsensitive) {
            label[range].foregroundColor = .brand
            label[range].backgroundColor = Color.brand.opacity(0.1)
        }
        return label
    }
}
