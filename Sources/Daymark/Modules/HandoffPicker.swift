import SwiftUI
import DaymarkCore

/// Picking is a separate, cancelable step. The editor keeps its text and
/// original links even if someone closes this list after changing a choice.
struct HandoffLinkPicker: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    let finish: ([TaskHandoff.Target]?) -> Void
    @State private var selected: [TaskHandoff.Target]
    @State private var query = ""
    @State private var kind: TaskHandoff.Target.Kind?
    @State private var highlight = 0
    @State private var catalog: (Input, [Row])?
    @State private var issue: String?
    @State private var limit = 60
    @FocusState private var focused: Bool

    init(task: WorkItem, selected: [TaskHandoff.Target], finish: @escaping ([TaskHandoff.Target]?) -> Void) {
        self.task = task
        self.finish = finish
        _selected = State(initialValue: selected)
    }

    private struct Input: Equatable {
        let revision: Int
        let kinds: [TaskHandoff.Target.Kind]
        let task: UUID
    }

    private struct Row: Identifiable {
        var id: UUID { target.id }
        let target: TaskHandoff.Target
        let title: String
        let related: Bool
        let date: Date
        let detail: String?
    }

    private var input: Input {
        Input(revision: model.revision, kinds: TaskHandoff.Target.Kind.allCases.filter { model.enabled($0.module) }, task: task.id)
    }

    private var matches: [Row] {
        guard let catalog, catalog.0 == input else { return [] }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return Array(catalog.1.lazy.filter { row in
            (kind == nil || row.target.kind == kind)
                && (term.isEmpty || row.title.localizedCaseInsensitiveContains(term) || row.detail?.localizedCaseInsensitiveContains(term) == true)
        }.prefix(limit + 1))
    }

    var body: some View {
        let result = matches
        let key = input
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose links").font(.system(size: 18, weight: .semibold))
                Spacer()
                InfoTag("\(selected.count) of \(TaskHandoff.linkLimit)", symbol: "link", color: .iris)
            }
            Text(task.title).font(.callout).foregroundStyle(.mutedInk).lineLimit(1).help(task.title)
            Picker("Type", selection: $kind) {
                Text("All").tag(TaskHandoff.Target.Kind?.none)
                ForEach(key.kinds, id: \.rawValue) { kind in
                    Text(kind.module.title).tag(Optional(kind))
                }
            }.pickerStyle(.segmented).labelsHidden()
            TextField("Find by title or worker name", text: $query).focused($focused)
                .onKeyPress(.upArrow) { highlight = max(0, highlight - 1); return .handled }
                .onKeyPress(.downArrow) {
                    if result.count > limit && highlight == limit - 1 { limit += 60 }
                    highlight = max(0, min(highlight + 1, result.count - 1))
                    return .handled
                }
                .onSubmit {
                    let current = matches
                    if current.indices.contains(highlight) { toggle(current[highlight].target) }
                }
            if let issue {
                Text(issue).foregroundStyle(.coral).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if key.kinds.isEmpty || (catalog?.0 == key && result.isEmpty) {
                EmptyPanel("Nothing to link", symbol: "link", message: query.isEmpty ? "Try another category." : "Try a different name.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if catalog?.0 != key {
                ProgressView("Finding links").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(Array(result.prefix(limit).enumerated()), id: \.element.target) { index, row in
                                rowButton(row, index: index).id(index)
                            }
                            if result.count > limit { Button("Show more") { limit += 60 } }
                        }.padding(.trailing, 3)
                    }
                    .onChange(of: highlight) { proxy.scrollTo(highlight) }
                    .onChange(of: kind) { proxy.scrollTo(0, anchor: .top) }
                }
            }
            Divider()
            HStack {
                Text(selected.count == TaskHandoff.linkLimit ? "Remove a link to choose another." : "Related records come first.")
                    .font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button("Keep selection") { finish(selected) }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
            }
        }
        .onAppear { focused = true }
        .onChange(of: query) { limit = 60; highlight = 0 }
        .onChange(of: kind) { limit = 60; highlight = 0 }
        .task(id: key) { await load(key) }
    }

    private func rowButton(_ row: Row, index: Int) -> some View {
        let chosen = selected.contains(row.target)
        let value = row.target.kind
        return Button { toggle(row.target) } label: {
            HStack(spacing: 10) {
                Image(systemName: chosen ? "checkmark.square.fill" : "square")
                    .foregroundStyle(chosen ? Color.brand : .mutedInk).font(.system(size: 15))
                InfoTag(value.label, symbol: value.symbol, color: value.tint, dense: true).fixedSize()
                Text(row.title).lineLimit(1).help(row.title)
                Spacer(minLength: 0)
                if let detail = row.detail {
                    Text(detail).lineLimit(1).foregroundStyle(.mutedInk).font(.caption).frame(maxWidth: 84, alignment: .trailing).help(detail)
                }
                if row.related { InfoTag("Related", color: .good, dense: true).fixedSize() }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(highlight == index ? Color.brand.opacity(0.09) : .paper, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!chosen && selected.count >= TaskHandoff.linkLimit)
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func toggle(_ target: TaskHandoff.Target) {
        guard model.enabled(target.kind.module) else { return }
        if let index = selected.firstIndex(of: target) { selected.remove(at: index) }
        else if selected.count < TaskHandoff.linkLimit { selected.append(target) }
    }

    private func load(_ key: Input) async {
        if let kind, !key.kinds.contains(kind) { self.kind = nil }
        issue = nil
        do {
            if key.kinds.contains(.note) { try await model.prepareSearchRecords(Note.self, for: key.revision) }
            if key.kinds.contains(.question) { try await model.prepareSearchRecords(ResearchQuestion.self, for: key.revision) }
            if key.kinds.contains(.run) { try await model.prepareSearchRecords(AgentRun.self, for: key.revision) }
            guard !Task.isCancelled, key == input else { return }
            let notes = key.kinds.contains(.note) ? model.items(Note.self) : []
            let questions = key.kinds.contains(.question) ? model.items(ResearchQuestion.self) : []
            let runs = key.kinds.contains(.run) ? model.items(AgentRun.self) : []
            let job = Task.detached(priority: .userInitiated) {
                var values: [Row] = []
                for note in notes {
                    try Task.checkCancellation()
                    values.append(Row(target: .init(.note, note.id), title: note.title, related: note.relatedTaskIDs.contains(key.task),
                                      date: note.updatedAt, detail: nil))
                }
                for question in questions {
                    try Task.checkCancellation()
                    values.append(Row(target: .init(.question, question.id), title: question.title, related: question.taskID == key.task,
                                      date: question.updatedAt, detail: nil))
                }
                for run in runs {
                    try Task.checkCancellation()
                    values.append(Row(target: .init(.run, run.id), title: run.title, related: run.taskID == key.task,
                                      date: run.updatedAt, detail: run.teamMemberName ?? run.agent))
                }
                values.sort {
                    if $0.related != $1.related { return $0.related }
                    if $0.date != $1.date { return $0.date > $1.date }
                    return $0.id.uuidString < $1.id.uuidString
                }
                return values
            }
            let values = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled, key == input else { return }
            catalog = (key, values)
            highlight = 0
        } catch {
            guard !Task.isCancelled, key == input else { return }
            issue = error.localizedDescription
        }
    }
}

struct HandoffSteps: View {
    let task: WorkItem
    let selected: UUID?
    let cancel: () -> Void
    let choose: (Step) -> Void
    @State private var query = ""
    @State private var highlight = 0
    @FocusState private var focused: Bool

    private var matches: [Step] {
        task.steps.filter { !$0.isDone && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
    }

    var body: some View {
        let current = matches
        VStack(alignment: .leading, spacing: 12) {
            Text("Return to a step").font(.system(size: 18, weight: .semibold))
            TextField("Find an unfinished step", text: $query).focused($focused)
                .onChange(of: query) { highlight = 0 }
                .onKeyPress(.upArrow) { highlight = max(0, highlight - 1); return .handled }
                .onKeyPress(.downArrow) { highlight = max(0, min(current.count - 1, highlight + 1)); return .handled }
                .onSubmit {
                    let fresh = matches
                    if fresh.indices.contains(highlight) { choose(fresh[highlight]) }
                }
            if current.isEmpty {
                EmptyPanel("No matching step", symbol: "checklist", message: "Try another search.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(Array(current.enumerated()), id: \.element.id) { index, step in
                                Button { choose(step) } label: {
                                    Label(step.title, systemImage: selected == step.id ? "bookmark.fill" : "circle")
                                        .lineLimit(2).help(step.title).frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(11).background(index == highlight ? Color.brand.opacity(0.1) : .paper,
                                                                in: RoundedRectangle(cornerRadius: 10))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(index)
                            }
                        }
                    }.onChange(of: highlight) { proxy.scrollTo(highlight) }
                }
            }
            HStack {
                Text("Selecting a step leaves it unfinished.").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            }
        }.onAppear { focused = true }
    }
}
