import SwiftUI
import DaymarkCore

struct CommandPalette: View {
    struct Entry: Identifiable {
        let id: String
        let label: String
        let detail: String
        let symbol: String
        let action: () -> Void
    }
    @EnvironmentObject var model: Workspace
    @State private var text = ""
    @State private var highlight = 0
    @FocusState private var focused: Bool
    var entries: [Entry] {
        var results: [Entry] = []
        func matches(_ value: String) -> Bool { text.isEmpty || value.localizedCaseInsensitiveContains(text) }
        for m in ModuleID.allCases where model.enabled(m) && matches(m.title) {
            results.append(Entry(id: m.id, label: m.title, detail: "Go to", symbol: m.symbol) { model.go(m) })
        }
        if model.enabled(.tasks) {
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
            for task in model.tasks.filter({ matches([$0.title,$0.notes,$0.tags.joined(separator: " ")].joined(separator: " ")) }).prefix(12) {
                results.append(Entry(id: task.id.uuidString, label: task.title, detail: "Task", symbol: task.isDone ? "checkmark.circle" : "circle") { model.editTask(task) })
            }
        }
        if model.enabled(.tasks) || model.enabled(.projects) {
            if matches("New project") {
                results.append(Entry(id: "newProject", label: "New project", detail: "⇧⌘N", symbol: "folder.badge.plus") {
                    model.modal = .project(Project(name: ""))
                })
            }
            for project in model.projects where !project.archived && matches(project.name) {
                results.append(Entry(id: project.id.uuidString, label: project.name, detail: "Project", symbol: "folder") {
                    model.go(model.enabled(.projects) ? .projects : .tasks, id: project.id)
                })
            }
            if model.enabled(.projects), !text.isEmpty {
                for project in model.projects where !project.archived {
                    for point in project.milestones ?? [] where matches(point.title) {
                        results.append(Entry(id: point.id.uuidString, label: point.title, detail: project.name, symbol: "flag") {
                            model.go(.projects, id: project.id, date: point.day)
                        })
                    }
                }
            }
        }
        if model.enabled(.library) && !text.isEmpty {
            for note in LibraryIndex(notes: model.items(Note.self)).search(text, limit: 8) {
                results.append(Entry(id: note.id.uuidString, label: note.title, detail: "Note", symbol: "doc.text") { model.go(.library, id: note.id) })
            }
        }
        if model.enabled(.research) && !text.isEmpty {
            for question in model.items(ResearchQuestion.self).filter({ matches($0.title) }).prefix(6) {
                results.append(Entry(id: question.id.uuidString, label: question.title, detail: "Research", symbol: "text.magnifyingglass") { model.go(.research, id: question.id) })
            }
        }
        if model.enabled(.routines) && !text.isEmpty {
            for routine in model.items(Routine.self).filter({ matches($0.title) }).prefix(5) {
                results.append(Entry(id: routine.id.uuidString, label: routine.title, detail: "Routine", symbol: "clock") { model.go(.routines, id: routine.id) })
            }
        }
        if model.enabled(.agents) && !text.isEmpty {
            if matches("Delegate to team") {
                results.append(Entry(id: "team", label: "Delegate to team", detail: "Agents", symbol: "person.2") { model.modal = .team(nil) })
            }
            for run in model.items(AgentRun.self).filter({ matches($0.title + " " + $0.summary) }).prefix(6) {
                results.append(Entry(id: run.id.uuidString, label: run.title, detail: run.status.label, symbol: "bubble.left") { model.go(.agents, id: run.id) })
            }
        }
        if model.enabled(.tasks) {
            results.append(Entry(id: "new", label: text.isEmpty ? "New task" : "Create “\(text)”", detail: "Task", symbol: "plus") { model.newTask(text) })
        }
        return results
    }
    var body: some View {
        let list = entries
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                TextField("Search tasks, notes, projects and pages", text: $text)
                    .focused($focused).textFieldStyle(.plain).font(.system(size: 17))
                    .onSubmit { if list.indices.contains(highlight) { list[highlight].action() } }
                    .onChange(of: text) { highlight = 0 }
                    .onKeyPress(.upArrow) { highlight = max(0, highlight - 1); return .handled }
                    .onKeyPress(.downArrow) { highlight = max(0, min(list.count - 1, highlight + 1)); return .handled }
                Button("Esc") { model.modal = nil }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 8)
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    if list.isEmpty { EmptyPanel("No results", symbol: "magnifyingglass", message: "Try a different search.") }
                    LazyVStack(spacing: 3) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                            Button(action: entry.action) {
                                HStack(spacing: 12) {
                                    Image(systemName: entry.symbol).foregroundStyle(.brand).frame(width: 19)
                                    Text(entry.label).lineLimit(1)
                                    Spacer()
                                    Text(entry.detail).foregroundStyle(.mutedInk).font(.caption)
                                }.padding(.horizontal, 11).frame(height: 34)
                                    .background(index == highlight ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                            }.id(index).buttonStyle(.plain).onHover { if $0 { highlight = index } }
                        }
                    }
                }.onChange(of: highlight) { scroller.scrollTo(highlight) }
            }.frame(height: 321)
        }.padding(18).frame(width: 540).onAppear { focused = true }
    }
}

struct ShortcutSheet: View {
    @Environment(\.dismiss) var dismiss
    let shortcuts = [
        ("Capture a task","⌘ N"),("Search and jump","⌘ K"),("Open Settings","⌘ ,"),
        ("Add a list of tasks","⇧ ⌘ L"),("Triage tasks","⇧ ⌘ I"),("Task templates","⇧ ⌘ T"),
        ("Go back","⌘ ["),("Go to a page","⌘ 1 – 9"),("Show or hide the sidebar","⌃ ⌘ S"),
        ("Undo the last offered change","⌘ Z"),("Close a sheet","Esc")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Keyboard shortcuts").font(.title2.bold())
            ForEach(shortcuts, id: \.0) { pair in
                HStack { Text(pair.0); Spacer(); Text(pair.1).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary) }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 425)
    }
}
