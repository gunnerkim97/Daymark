import SwiftUI
import DaymarkCore

struct ShortlistPicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let tasks: [WorkItem]
    let selected: Set<UUID>
    @Binding var places: Int?
    let start: ([WorkItem], Int) -> Void
    @State private var restrictToSelection = true
    @State private var picked: Set<UUID>?
    @State private var query = ""

    var body: some View {
        let source = restrictToSelection && !selected.isEmpty ? tasks.filter { selected.contains($0.id) } : tasks
        let graph = model.dependencies
        let open = source.filter { !$0.isDone }
        let ready = open.filter { !graph.blocked($0) }
        let chosen = picked.map { ids in ready.filter { ids.contains($0.id) } } ?? (ready.count <= 16 ? ready : [])
        let ids = Set(chosen.map(\.id))
        let count = max(1, min(chosen.count, places ?? (chosen.count > 2 ? 2 : 1)))
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? ready : ready.filter { $0.title.localizedCaseInsensitiveContains(term) }

        HStack(spacing: 7) {
            if !selected.isEmpty {
                Picker("Start with", selection: $restrictToSelection) {
                    Text("Selection").tag(true)
                    Text("All matches").tag(false)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 196)
                .onChange(of: restrictToSelection) { picked = nil; places = nil; query = "" }
            } else {
                Text("Choose 2–16 tasks").font(.headline)
            }
            Spacer()
            InfoTag("\(ready.count) ready", symbol: "checkmark.circle", color: .good)
            if open.count > ready.count {
                InfoTag("\(open.count - ready.count) waiting", symbol: "link", color: .amber)
            }
            if source.count > open.count {
                InfoTag("\(source.count - open.count) done", color: .mutedInk)
            }
        }
        Text("Only open tasks with no outstanding prerequisites can enter the shortlist.")
            .font(.callout).foregroundStyle(.mutedInk)
        if ready.count < 2 {
            EmptyPanel("Two ready tasks needed", symbol: "checklist",
                       message: !selected.isEmpty && restrictToSelection ?
                        "Try All matches to include other tasks in this list." :
                        "Try a wider filter in Tasks, add work or finish a prerequisite.")
        } else {
            HStack(spacing: 10) {
                TextField("Find a task by title", text: $query).textFieldStyle(.roundedBorder)
                if !term.isEmpty {
                    Button("Clear search") { query = "" }.buttonStyle(.link)
                }
                Button(matches.count > 16 ? "Use first 16" : "Use all shown") {
                    picked = Set(matches.prefix(16).map(\.id))
                }
                .disabled(matches.isEmpty)
                .help("Replace your checkmarks with up to 16 visible tasks")
                Button("Clear") { picked = [] }.disabled(chosen.isEmpty)
            }
            candidates(matches, checked: ids)
        }
        Divider()
        HStack(spacing: 10) {
            InfoTag("\(chosen.count) checked", symbol: "checkmark.square", color: .brand)
                .accessibilityLabel("\(chosen.count) tasks included, 16 maximum")
            Picker("Places", selection: Binding(get: { count }, set: { places = $0 })) {
                ForEach(1...max(1, chosen.count), id: \.self) { Text(String($0)).tag($0) }
            }
            .frame(width: 112).disabled(chosen.count < 2)
            .help("How many tasks do you want to keep?")
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(chosen.count == count ? "Review" : "Compare") { start(chosen, count) }
                .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                .disabled(!(2...16).contains(chosen.count))
                .help("Start with the checked tasks (⌘Return)")
                // Rebind the keyboard action when the checkmarks or Places change.
                .id(chosen.map(\.id)).id(count)
        }
    }

    private func candidates(_ matches: [WorkItem], checked: Set<UUID>) -> some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    if matches.isEmpty {
                        EmptyPanel("No matching title", symbol: "magnifyingglass",
                                   message: "Clear search to see all ready tasks.").frame(height: 180)
                    } else {
                        ForEach(matches) { task in
                            candidate(task, checked: checked)
                            if task.id != matches.last?.id { Divider().padding(.leading, 37) }
                        }
                    }
                } header: { candidateHeader }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 17)).panel(padding: 0)
    }

    private var candidateHeader: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Task")
                Spacer()
                Text("Estimate").frame(width: 66, alignment: .trailing)
                Text("Deadline").frame(width: 88, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            .padding(.horizontal, 14).padding(.vertical, 9)
            Divider()
        }.background(.paper)
    }

    private func candidate(_ task: WorkItem, checked: Set<UUID>) -> some View {
        let pickedTask = checked.contains(task.id)
        let full = !pickedTask && checked.count >= 16
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { pickedTask }, set: { on in
                var next = checked
                if on && next.count < 16 { next.insert(task.id) }
                if !on { next.remove(task.id) }
                picked = next
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: task.title).lineLimit(1).help(task.title)
                    if let id = task.projectID, let project = model.item(Project.self, id: id) {
                        Text(verbatim: project.name).lineLimit(1).font(.caption).foregroundStyle(.mutedInk)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.checkbox).disabled(full)
            .help(full ? "Uncheck another task to include this one" : task.title)
            Text(Display.minutes(task.duration)).frame(width: 66, alignment: .trailing)
            Text(task.deadline?.formatted(.dateTime.month(.abbreviated).day()) ?? "None")
                .foregroundStyle(task.deadline == nil ? Color.mutedInk : Color.ink)
                .frame(width: 88, alignment: .trailing)
        }
        .font(.system(size: 13)).monospacedDigit().padding(.horizontal, 14).padding(.vertical, 7)
    }
}
