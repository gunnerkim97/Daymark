import SwiftUI
import DaymarkCore

struct PinChooser: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selection: ModuleID
    @State private var query = ""
    @State private var singleTask = false
    @FocusState private var focused: Bool
    let choose: (BoardItem) -> Void

    init(initial: ModuleID = .tasks, choose: @escaping (BoardItem) -> Void) {
        _selection = State(initialValue: initial)
        self.choose = choose
    }

    private struct Choice: Identifiable {
        let item: BoardItem
        let title: String
        let info: String
        var id: String { item.id }
    }

    private func choices(_ module: ModuleID) -> [Choice] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func match(_ title: String) -> Bool { term.isEmpty || title.localizedCaseInsensitiveContains(term) }
        switch module {
        case .tasks:
            if singleTask {
                return model.tasks.filter { !$0.isDone && match($0.title) }
                    .sorted(by: WorkItem.plannedOrder).prefix(101).map { item in
                        let info = model.dependencies.blocked(item) ? "Waiting" : Display.minutes(item.duration)
                        return Choice(item: BoardItem(taskID: item.id), title: item.title, info: info)
                    }
            }
            return (model.taskViews + TaskViewRule.starters).filter { match($0.name) }.map { view in
                Choice(item: BoardItem(.tasks, view.id), title: view.name, info: view.isStarter ? "Starter" : "Saved view")
            }
        case .library:
            return model.items(Note.self).lazy.filter { match($0.title) }.prefix(100).map { note in
                Choice(item: BoardItem(.library, note.id), title: note.title,
                       info: note.displayMeeting != nil ? "Meeting" : note.updatedAt.formatted(.dateTime.month(.abbreviated).day()))
            }
        case .projects:
            return model.projects.filter { !$0.archived && match($0.name) }.map { project in
                Choice(item: BoardItem(.projects, project.id), title: project.name, info: "\(model.openTaskCount(in: project.id)) open")
            }
        case .research:
            return model.items(ResearchQuestion.self).filter { match($0.title) }.map { question in
                Choice(item: BoardItem(.research, question.id), title: question.title,
                       info: question.sourceIDs.count == 1 ? "1 source" : "\(question.sourceIDs.count) sources")
            }
        default: return []
        }
    }

    var body: some View {
        let modules = BoardItem.supported.filter(model.enabled)
        let active = modules.contains(selection) ? selection : modules.first
        let list = active.map(choices) ?? []
        let pinned = Set(model.prefs.visibleBoard)
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Pin to Dashboard").font(.title2.bold())
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("Type", selection: $selection) {
                ForEach(modules) { module in Text(module.title).tag(module) }
            }.labelsHidden().pickerStyle(.segmented)
            if active == .tasks {
                HStack {
                    Picker("Show", selection: $singleTask) {
                        Text("Saved views").tag(false)
                        Text("Individual tasks").tag(true)
                    }.pickerStyle(.segmented).frame(maxWidth: 289)
                    Spacer()
                    if singleTask { Text("Open tasks").foregroundStyle(.mutedInk).font(.callout) }
                }.onChange(of: singleTask) { query = ""; focused = true }
            }
            TextField("Search by name", text: $query).focused($focused)
                .onSubmit {
                    let current = BoardItem.supported.filter(model.enabled)
                    let results = (current.contains(selection) ? selection : current.first).map(choices) ?? []
                    if results.count == 1, let item = results.first?.item, !model.prefs.visibleBoard.contains(item) { choose(item) }
                }
            if list.isEmpty {
                EmptyPanel(query.isEmpty ? "Nothing to pin yet" : "No matches", symbol: "pin",
                           message: query.isEmpty ? "Create an item first, then come back here." : "Search for another name.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(list.prefix(100)) { choice in
                            let current = pinned.contains(choice.item)
                            Button { choose(choice.item) } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: choice.item.symbol).foregroundStyle(choice.item.color).frame(width: 20)
                                    Text(choice.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    InfoTag(choice.info, color: .mutedInk, dense: true)
                                    Image(systemName: current ? "checkmark" : "pin")
                                        .foregroundStyle(current ? Color.good : .brand).frame(width: 20)
                                }.padding(10).frame(minHeight: 45)
                                    .background(.paper, in: RoundedRectangle(cornerRadius: 9))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(current)
                                .accessibilityValue(current ? "Pinned" : "Available")
                                .help(current ? "Already on this dashboard" : "Pin \(choice.title)")
                        }
                        if list.count >= 100 { Text("Search for more results.").foregroundStyle(.mutedInk) }
                    }
                }.id((active?.rawValue ?? "") + String(singleTask))
            }
            Text("Pinned cards stay in sync. You can resize or move them like other widgets.")
                .font(.callout).foregroundStyle(.mutedInk)
        }.padding(20).frame(width: 505, height: 437).foregroundStyle(.ink)
            .onAppear { selection = active ?? selection; focused = true }
            .onChange(of: selection) { _, _ in query = ""; focused = true }
    }
}
