import SwiftUI
import DaymarkCore

struct BriefEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: BriefPlan
    @State private var draft: BriefPlan
    @State private var search = ""
    @State private var discard = false
    @State private var error: String?
    @FocusState private var typing: Bool

    init(plan: BriefPlan) {
        self.original = plan
        _draft = State(initialValue: plan)
    }
    private var date: Date { TaskCapture.date(original.dayKey, calendar: Calendar(identifier: .gregorian)) ?? model.now }
    private var invalid: Bool {
        draft == original || draft.intention.count > BriefPlan.intentionLimit || draft.taskIDs.count > BriefPlan.taskLimit
    }

    private func matches(_ value: BriefSnapshot) -> [WorkItem] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = Set(draft.taskIDs)
        let projects = term.isEmpty ? Set<UUID>() : Set(model.projects.filter { $0.name.localizedCaseInsensitiveContains(term) }.map(\.id))
        let recommended = term.isEmpty ? value.suggestions.filter { !choices.contains($0.id) } : []
        let first = Set(recommended.map(\.id))
        let more = model.tasks.filter {
            !choices.contains($0.id) && !first.contains($0.id) && !$0.isDone &&
            (term.isEmpty || $0.title.localizedCaseInsensitiveContains(term) ||
             $0.tags.contains { $0.localizedCaseInsensitiveContains(term) } ||
             $0.projectID.map(projects.contains) == true)
        }.sorted(by: WorkItem.plannedOrder)
        return recommended + more.prefix(60)
    }

    var body: some View {
        let allowTasks = model.enabled(.tasks) && (!draft.taskIDs.isEmpty || model.openTaskCount() > 0)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Plan your day").font(.title2.bold())
                Spacer()
                Text(date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.mutedInk)
            }
            TextField("What would make this day worthwhile?", text: $draft.intention, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...3).focused($typing).accessibilityLabel("Intention")
            if draft.intention.count > BriefPlan.intentionLimit {
                Text("Shorten your intention by \(draft.intention.count - BriefPlan.intentionLimit) characters.")
                    .font(.callout).foregroundStyle(.coral)
            }
            if allowTasks {
                let value = model.briefing(date)
                HStack {
                    Text("Priorities").font(.headline)
                    InfoTag("\(draft.taskIDs.count) of 3", color: .tide)
                    Spacer()
                    let total = draft.taskIDs.compactMap { model.dependencies.items[$0] }
                        .reduce(0) { $0 + ($1.isDone ? 0 : $1.duration) }
                    Text(Display.minutes(total) + " left").monospacedDigit().foregroundStyle(.mutedInk)
                }
                if draft.taskIDs.isEmpty {
                    Text("Choose up to three open tasks. Their scheduled times stay the same.")
                        .font(.callout).foregroundStyle(.mutedInk)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(draft.taskIDs.enumerated()), id: \.element) { index, id in
                            let task = model.dependencies.items[id]
                            HStack(spacing: 7) {
                                Text(String(index + 1)).foregroundStyle(.tide).font(.callout.bold()).frame(width: 22)
                                Text(task?.title ?? "Unavailable task").strikethrough(task?.isDone == true)
                                    .lineLimit(1).help(task?.title ?? "This task was deleted")
                                Spacer()
                                IconButton("Move earlier", "chevron.up") { draft.taskIDs.swapAt(index, index - 1) }
                                    .disabled(index == 0)
                                IconButton("Move later", "chevron.down") { draft.taskIDs.swapAt(index, index + 1) }
                                    .disabled(index + 1 == draft.taskIDs.count)
                                IconButton("Remove priority", "minus.circle") { draft.taskIDs.removeAll { $0 == id } }
                            }.padding(.horizontal, 7).frame(height: 35)
                        }
                    }.background(.paper, in: RoundedRectangle(cornerRadius: 10))
                }
                if draft.taskIDs.count == BriefPlan.taskLimit {
                    Text("To choose a different priority, remove one from this list.")
                        .font(.callout).foregroundStyle(.mutedInk)
                } else {
                    TextField("Find a task, project or tag", text: $search).textFieldStyle(.roundedBorder)
                    let options = matches(value)
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            if options.isEmpty {
                                Text(search.isEmpty ? "No other open tasks" : "No matching tasks").foregroundStyle(.mutedInk)
                                    .frame(maxWidth: .infinity, minHeight: 64)
                            }
                            ForEach(options) { task in
                                Button { draft.taskIDs.append(task.id) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "plus.circle").foregroundStyle(.brand)
                                        Text(task.title).lineLimit(1)
                                        Spacer(minLength: 0)
                                        if model.dependencies.blocked(task) {
                                            InfoTag("Waiting", symbol: "link", color: .amber, dense: true)
                                        } else if let deadline = task.deadline {
                                            InfoTag(deadline.formatted(.dateTime.month(.abbreviated).day()), symbol: "flag", color: .amber, dense: true)
                                        } else if let scheduled = task.day {
                                            InfoTag(scheduled.formatted(.dateTime.month(.abbreviated).day()), symbol: "calendar", color: .brand, dense: true)
                                        }
                                        Text(Display.minutes(task.duration)).monospacedDigit().foregroundStyle(.mutedInk)
                                            .frame(width: 62, alignment: .trailing)
                                    }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
                                }.buttonStyle(.plain).help(task.title).disabled(draft.taskIDs.count >= BriefPlan.taskLimit)
                            }
                        }
                    }.frame(height: 148)
                }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.coral).lineLimit(3) }
            Divider()
            HStack {
                Button("Cancel") { if draft == original { dismiss() } else { discard = true } }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save briefing") { save() }.keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent).disabled(invalid)
            }
        }.padding(20).frame(width: 554)
            .onAppear { typing = true }
            .interactiveDismissDisabled(original != draft)
            .alert("Discard these changes?", isPresented: $discard) {
                Button("Keep editing", role: .cancel) {}
                Button("Discard", role: .destructive) { dismiss() }
            }
    }

    private func save() {
        guard model.enabled(.briefing), !invalid else { return }
        do {
            let saved = try draft.save(in: model.db, replacing: original)
            model.reload()
            if saved != original {
                model.toast("Briefing saved") { [weak model] in
                    model?.write { try saved.restore(original, in: $0) }
                }
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
