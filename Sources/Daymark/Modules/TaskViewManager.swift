import SwiftUI
import DaymarkCore

struct TaskViewDraft: Identifiable {
    let original: TaskViewRule?
    let value: TaskViewRule
    var id: UUID { value.id }

    init(selected: TaskViewRule? = nil, seed: TaskViewRule = .init()) {
        if let selected, !selected.isStarter {
            original = selected
            value = selected
        } else {
            original = nil
            let input = selected ?? seed
            let name = input.isStarter ? String(input.name.prefix(114)) + " copy" : input.name
            var fresh = input.copy(named: name)
            if input.isStarter { fresh.pinned = true }
            value = fresh
        }
    }
}

struct TaskViewManager: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let selected: TaskViewRule?
    let seed: TaskViewRule
    private let direct: Bool
    @State private var draft: TaskViewDraft?
    @State private var deleting: TaskViewRule?
    @State private var problem: String?

    init(selected: TaskViewRule? = nil, seed: TaskViewRule = .init(), editing: Bool = false) {
        self.selected = selected
        self.seed = seed
        direct = editing
        _draft = State(initialValue: editing ? TaskViewDraft(selected: selected, seed: seed) : nil)
    }

    var body: some View {
        Group {
            if let draft {
                TaskViewEditor(draft: draft, cancel: {
                    if direct { dismiss() }
                    else { self.draft = nil }
                }, open: open).id(draft.id)
            } else {
                TaskViewBrowser(selected: selected, problem: problem, open: open,
                                create: { problem = nil; draft = TaskViewDraft(seed: seed) },
                                edit: { rule in problem = nil; draft = TaskViewDraft(selected: rule) },
                                copy: duplicate, pin: pin, remove: { deleting = $0 }, done: { dismiss() })
            }
        }
        .padding(20).frame(width: 590, height: draft == nil && model.taskViews.isEmpty ? 434 : 526).background(.canvas)
        .confirmationDialog("Remove this saved view?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { rule in
            Button("Remove view", role: .destructive) { remove(rule) }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { rule in
            Text("“\(rule.name)” will disappear from saved views. All tasks will stay in your workspace.")
        }
    }

    private func open(_ rule: TaskViewRule) {
        guard model.enabled(.tasks) else { return }
        dismiss()
        model.showTaskGroup(rule.id)
    }

    private func duplicate(_ rule: TaskViewRule) {
        problem = nil
        let names = Set(model.taskViews.map { $0.name.lowercased() })
        let base = String(rule.name.prefix(105)) + " copy"
        var name = base
        var i = 2
        while names.contains(name.lowercased()) {
            name = base + " \(i)"
            i += 1
        }
        draft = TaskViewDraft(seed: rule.copy(named: name))
    }

    private func remove(_ rule: TaskViewRule) {
        do {
            try TaskViewStore(database: model.db).delete(rule)
            problem = nil
            model.reload()
            if model.page == .tasks && model.selection == rule.id {
                dismiss()
                model.showTaskGroup()
            }
        } catch {
            model.reload()
            problem = error.localizedDescription
        }
    }

    private func pin(_ rule: TaskViewRule) {
        do {
            var updated = rule
            updated.pinned.toggle()
            try TaskViewStore(database: model.db).save(updated, replacing: rule)
            model.reload()
            problem = nil
        } catch {
            model.reload()
            problem = error.localizedDescription
        }
    }
}

private struct TaskViewBrowser: View {
    @EnvironmentObject private var model: Workspace
    let selected: TaskViewRule?
    let problem: String?
    let open: (TaskViewRule) -> Void
    let create: () -> Void
    let edit: (TaskViewRule) -> Void
    let copy: (TaskViewRule) -> Void
    let pin: (TaskViewRule) -> Void
    let remove: (TaskViewRule) -> Void
    let done: () -> Void
    @State private var query = ""
    @State private var highlighted: UUID?
    @FocusState private var focused: Bool

    var body: some View {
        let saved = model.taskViews
        let mine = saved.filter(matches)
        let examples = TaskViewRule.starters.filter(matches)
        let all = mine + examples
        let active = all.first { $0.id == highlighted } ?? all.first
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Text("Saved views").font(.title2.weight(.semibold))
                Spacer(minLength: 0)
                TextField("Find a view", text: $query).textFieldStyle(.roundedBorder)
                    .frame(width: 182).focused($focused)
                    .onSubmit(openCurrent)
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                Button("New view", systemImage: "plus", action: create)
                    .buttonStyle(.borderedProminent).keyboardShortcut("n")
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if all.isEmpty {
                            EmptyPanel("No matching views", symbol: "magnifyingglass", message: "Try another name.")
                                .frame(maxWidth: .infinity, minHeight: 235)
                            Button("Clear search") { query = "" }.frame(maxWidth: .infinity)
                        }
                        if !mine.isEmpty {
                            section("My views", count: mine.count)
                            ForEach(mine) { rule in row(rule, active: active, compact: !saved.isEmpty) }
                        }
                        if !examples.isEmpty {
                            if mine.isEmpty && query.isEmpty {
                                Text("Open a starter or save your own filters. The list updates with your tasks.")
                                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                            }
                            section("Starters", count: examples.count).padding(.top, mine.isEmpty ? 3 : 8)
                            ForEach(examples) { rule in row(rule, active: active, compact: !saved.isEmpty) }
                        }
                    }.padding(2)
                }.scrollIndicators(.never)
                .onChange(of: active?.id) { _, id in if let id { proxy.scrollTo(id) } }
                .onAppear {
                    focused = true
                    highlighted = selected?.id
                    if let id = selected?.id { proxy.scrollTo(id) }
                }
                .onChange(of: query) { highlighted = nil }
            }
            Divider()
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up")
                    Image(systemName: "arrow.down")
                    Text("Choose a view")
                }.font(.system(size: 12)).foregroundStyle(.mutedInk)
                Spacer()
                Button("Close", action: done).keyboardShortcut(.cancelAction)
                Button("Open view", action: openCurrent)
                    .keyboardShortcut(.defaultAction).disabled(active == nil)
            }
        }
    }

    private func matches(_ rule: TaskViewRule) -> Bool {
        query.isEmpty || rule.name.localizedCaseInsensitiveContains(query)
    }

    // The field editor can retain its submit closure while selection
    // changes. Read the current cursor at key time, including during IME use.
    private var available: [TaskViewRule] { (model.taskViews + TaskViewRule.starters).filter(matches) }

    private func openCurrent() {
        let rows = available
        if let row = rows.first(where: { $0.id == highlighted }) ?? rows.first {
            open(row)
        }
    }

    private func move(_ amount: Int) {
        let all = available
        guard !all.isEmpty else { return }
        let index = all.firstIndex(where: { $0.id == highlighted }) ?? 0
        highlighted = all[max(0, min(index + amount, all.count - 1))].id
    }

    private func section(_ title: String, count: Int) -> some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text("\(count)").font(.system(size: 12)).foregroundStyle(.mutedInk).monospacedDigit()
            Spacer()
        }.padding(.horizontal, 2)
    }

    private func row(_ rule: TaskViewRule, active: TaskViewRule?, compact: Bool) -> some View {
        TaskViewChoice(rule: rule, compact: compact, highlighted: active?.id == rule.id,
                       open: { open(rule) }, edit: { edit(rule) }, copy: { copy(rule) },
                       pin: { pin(rule) }, remove: { remove(rule) })
    }
}

private struct TaskViewChoice: View {
    @EnvironmentObject private var model: Workspace
    let rule: TaskViewRule
    let compact: Bool
    let highlighted: Bool
    let open: () -> Void
    let edit: () -> Void
    let copy: () -> Void
    let pin: () -> Void
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        let projectIssue = rule.issue(projects: model.projects)
        let count = rule.count(model.tasks, projects: model.projects, now: model.now)
        HStack(spacing: 10) {
            Button(action: open) {
                Image(systemName: rule.taskViewSymbol).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(rule.taskViewTint).frame(width: 35, height: 35)
                    .background(rule.taskViewTint.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
            }.buttonStyle(.plain).accessibilityLabel("Open \(rule.name)")
            VStack(alignment: .leading, spacing: 5) {
                Button(action: open) {
                    Text(rule.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(rule.name)
                TaskViewConditions(rule: rule)
            }
            if let projectIssue {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.amber)
                    .help(projectIssue).accessibilityLabel(projectIssue)
            } else {
                Button(action: open) {
                    VStack(spacing: 2) {
                        Text("\(count)").font(.system(size: 16, weight: .medium)).monospacedDigit()
                        Text(count == 1 ? "task" : "tasks").font(.system(size: 11)).foregroundStyle(.mutedInk)
                    }.frame(minWidth: 38).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open matching tasks")
            }
            if rule.isStarter {
                Button("Customize", action: edit).frame(width: 92, alignment: .trailing)
            } else {
                HStack(spacing: 2) {
                    IconButton(rule.pinned ? "Unpin from sidebar" : "Pin to sidebar", rule.pinned ? "pin.slash" : "pin", action: pin)
                    IconButton("Edit view", "pencil", action: edit)
                    Menu {
                        PinToBoard(item: BoardItem(.tasks, rule.id))
                        Button("Duplicate…", systemImage: "plus.square.on.square", action: copy)
                        Divider()
                        Button("Remove view…", systemImage: "trash", role: .destructive, action: remove)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 28)
                    .accessibilityLabel("More view actions")
                }.frame(width: 92, alignment: .trailing)
            }
        }
        .padding(.horizontal, 13).frame(height: compact ? 61 : 72)
        .background(hover ? Color.brand.opacity(0.04) : .paper, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(highlighted ? Color.brand : .line, lineWidth: highlighted ? 1.5 : 0.8).allowsHitTesting(false))
        .onHover { hover = $0 }
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}
