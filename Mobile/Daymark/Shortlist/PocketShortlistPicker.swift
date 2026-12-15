import SwiftUI

struct PocketShortlistPicker: View {
    let tasks: [WorkItem]
    let graph: TaskDependencies
    let projects: [UUID: String]
    let canExpand: Bool
    @Binding var allTasks: Bool
    @Binding var picked: Set<UUID>?
    @Binding var places: Int?
    let begin: ([WorkItem], Int) -> Void
    @State private var query = ""

    var body: some View {
        let open = tasks.filter { !$0.isDone }
        let ready = open.filter { PocketShortlistRound.ready($0, graph: graph) }
        let chosen = picked.map { ids in ready.filter { ids.contains($0.id) } } ?? (ready.count <= 16 ? ready : [])
        let checked = Set(chosen.map(\.id))
        let count = max(1, min(chosen.count, places ?? (chosen.count > 2 ? 2 : 1)))
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? ready : ready.filter { $0.title.localizedCaseInsensitiveContains(term) }
        List {
            Section {
                if canExpand || allTasks {
                    Picker("Include", selection: $allTasks) {
                        Text("Current list").tag(false)
                        Text("All tasks").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: allTasks) { picked = nil; places = nil; query = "" }
                }
                if ready.count >= 2 {
                    Picker("Places on shortlist", selection: Binding(get: { count }, set: { places = $0 })) {
                        ForEach(1...max(1, chosen.count), id: \.self) { Text(String($0)).tag($0) }
                    }
                    .disabled(chosen.count < 2)
                    .accessibilityIdentifier("shortlist.places")
                }
                if open.count > ready.count {
                    LabeledContent("Waiting on prerequisites", value: String(open.count - ready.count))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            } footer: {
                Text("Compare two tasks at a time until you fill the places. Choices stay in this sheet and leave priorities and dates unchanged.")
            }

            if ready.count < 2 {
                ContentUnavailableView {
                    Label("Two ready tasks needed", systemImage: "checklist")
                } description: {
                    Text("Choose a wider list, add tasks or finish a prerequisite first.")
                } actions: {
                    if canExpand && !allTasks {
                        Button("Show all tasks") { allTasks = true }.buttonStyle(.bordered)
                    }
                }
            } else {
                Section {
                    controls(matches, checked: checked)
                    if matches.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        ForEach(matches) { task in
                            candidate(task, checked: checked)
                        }
                    }
                } header: {
                    HStack {
                        Text("Ready")
                        Spacer()
                        Text(matches.count, format: .number).monospacedDigit()
                    }
                } footer: {
                    Text("Only open tasks whose prerequisites are complete can enter this comparison.")
                }
            }
        }
        .searchable(text: $query, prompt: "Find a task by title")
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if ready.count >= 2 {
                HStack {
                    Text("\(chosen.count) of 16").monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityLabel("\(chosen.count) selected, 16 maximum")
                    Spacer()
                    Button(chosen.count == count ? "Review" : "Compare") { begin(chosen, count) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!(2...16).contains(chosen.count))
                        .keyboardShortcut(.return, modifiers: .command)
                        .accessibilityIdentifier("shortlist.compare")
                }
                .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
            }
        }
    }

    private func controls(_ matches: [WorkItem], checked: Set<UUID>) -> some View {
        HStack {
            Button(matches.count > 16 ? "Use first 16" : "Use all shown") {
                picked = Set(matches.prefix(16).map(\.id))
            }
            .disabled(matches.isEmpty).accessibilityHint("Replace the current selection")
            Spacer()
            Button("Clear") { picked = [] }.disabled(checked.isEmpty)
        }
        .buttonStyle(.borderless).frame(minHeight: 44)
    }

    private func candidate(_ task: WorkItem, checked: Set<UUID>) -> some View {
        let included = checked.contains(task.id)
        return Button {
            var next = checked
            if included { next.remove(task.id) }
            else if next.count < 16 { next.insert(task.id) }
            picked = next
        } label: {
            HStack(spacing: 12) {
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(included ? Color.accentColor : Color.secondary)
                ShortlistTaskSummary(task: task, projects: projects)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!included && checked.count >= 16)
        .accessibilityAddTraits(included ? .isSelected : [])
        .accessibilityHint(included ? "Remove from comparison" : "Include in comparison")
    }
}

struct ShortlistTaskSummary: View {
    let task: WorkItem
    let projects: [UUID: String]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                if let id = task.projectID {
                    Label(projects[id] ?? "Unavailable project", systemImage: "folder")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let due = task.deadline {
                    Label("Due \(due.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar.badge.clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(ScheduleStyle.duration(task.duration)).font(.subheadline).monospacedDigit()
                .foregroundStyle(.secondary).fixedSize()
        }
    }
}
