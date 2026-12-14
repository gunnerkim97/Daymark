import SwiftUI
import DaymarkCore

struct AgentDetail: View {
    @EnvironmentObject private var model: Workspace
    let run: AgentRun
    let back: () -> Void
    let retry: (AgentRequest) -> Void
    @State private var showSteps = false
    @State private var delete = false
    @State private var showRequest = false

    private var task: WorkItem? {
        guard model.enabled(.tasks), let id = run.taskID else { return nil }
        return model.item(WorkItem.self, id: id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Button("Runs", systemImage: "chevron.left", action: back)
                Spacer()
                if !run.status.isTerminal {
                    Button(run.provider == .external ? "Stop tracking" : "Cancel run", systemImage: "stop.circle") {
                        model.write { db in try AgentService(database: db).cancel(run.id) }
                    }.help(run.provider == .external ? "Stop receiving updates. The external process will keep running." : "Cancel run")
                } else {
                    if run.status == .completed && !run.output.isEmpty {
                        Button("Follow up", systemImage: "arrowshape.turn.up.left") {
                            var next = run.request
                            next.prompt = ""
                            next.parentRunID = run.id
                            if !model.enabled(.tasks) || task == nil { next.taskID = nil }
                            if !model.enabled(.library) { next.noteIDs = [] }
                            retry(next)
                        }.buttonStyle(.borderedProminent)
                    }
                    if run.provider != .external {
                        Button(run.status == .completed ? "Run again" : "Retry", systemImage: "arrow.clockwise") {
                            retry(run.request)
                        }
                    }
                    IconButton("Delete run", "trash") { delete = true }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    overview
                    if let id = run.parentRunID, let parent = model.item(AgentRun.self, id: id) {
                        Button("In reply to · " + parent.title, systemImage: "arrow.turn.up.left") { model.go(.agents, id: id) }
                            .lineLimit(1).buttonStyle(.plain).foregroundStyle(.brand)
                    }
                    if !run.output.isEmpty { result }
                    if !run.prompt.isEmpty || task != nil || !run.noteIDs.isEmpty { context }
                    let replies = model.items(AgentRun.self).filter { $0.parentRunID == run.id }
                    if !replies.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Follow-ups").font(.headline)
                            ForEach(replies) { reply in
                                Button { model.go(.agents, id: reply.id) } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: "arrow.turn.down.right").foregroundStyle(.mutedInk)
                                        Text(reply.title).lineLimit(1)
                                        Spacer()
                                        AgentActivityLabel(status: reply.status)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.panel()
                    }
                    if run.status.isTerminal { usage }
                }.padding(.bottom, 8)
            }
        }
        .alert("Delete this run?", isPresented: $delete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { if model.remove(run) { back() } }
        } message: { Text("Its result and usage will be removed from your history. Saved notes and tasks will stay.") }
        .sheet(isPresented: $showSteps) {
            if let task {
                AgentSteps(task: task, steps: run.suggestedSteps)
            } else {
                Text("The task is no longer available.").padding(28)
            }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(run.provider == .external ? run.agent : "\(run.role.label) · \(run.agent)",
                      systemImage: run.provider == .external ? "terminal" : run.role.symbol)
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk).lineLimit(1)
                Spacer()
                AgentActivityLabel(status: run.status)
            }
            Text(run.title).font(.system(size: 18, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if run.status != .completed || run.output.isEmpty || run.provider == .external {
                Text(run.summary).foregroundStyle(run.status == .failed ? Color.coral : .ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack(spacing: 6) {
                if !run.status.isTerminal && run.status != .blocked { ProgressView().controlSize(.small) }
                Text(run.createdAt.formatted(date: .abbreviated, time: .shortened)).lineLimit(1)
                Text("·")
                if let end = run.finishedAt {
                    let seconds = max(0, Int(end.timeIntervalSince(run.startedAt ?? run.createdAt)))
                    Text(seconds == 0 ? "<1s" : Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
                } else {
                    Text(run.startedAt ?? run.createdAt, style: .timer)
                }
                Spacer()
            }.font(.system(size: 12)).monospacedDigit().foregroundStyle(.mutedInk)
        }.panel()
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Result").font(.system(size: 15, weight: .semibold))
                Spacer()
                if run.status == .completed {
                    Menu("Save as") {
                        if model.enabled(.library) { Button("Library note") { saveNote() } }
                        if model.enabled(.tasks) { Button("New task…") { createTask() } }
                        if task != nil && !run.suggestedSteps.isEmpty {
                            Button("Task steps…") { showSteps = true }
                        }
                    }.fixedSize().disabled(!model.enabled(.library) && !model.enabled(.tasks))
                }
                IconButton("Copy result", "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(run.output, forType: .string)
                    model.toast("Result copied")
                }
            }
            Text(verbatim: run.output).textSelection(.enabled).lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !run.prompt.isEmpty {
                DisclosureGroup("Request", isExpanded: $showRequest) {
                    Text(verbatim: run.prompt).lineSpacing(3).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                }
            }
            if let task {
                Button(task.title, systemImage: "checklist") { model.editTask(task) }
                    .buttonStyle(.plain).foregroundStyle(.brand).lineLimit(1)
            }
            if model.enabled(.library) {
                ForEach(run.noteIDs, id: \.self) { id in
                    if let note = model.item(Note.self, id: id) {
                        Button(note.title, systemImage: "doc.text") { model.go(.library, id: id) }
                            .buttonStyle(.plain).foregroundStyle(.brand).lineLimit(1)
                    }
                }
            }
            if let destination = run.destination {
                Text("Destination · \(destination)").font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(2)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var usage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Usage").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(run.model.isEmpty ? run.provider.label : run.model).foregroundStyle(.mutedInk).lineLimit(1)
            }
            if let input = run.usage.inputTokens, let output = run.usage.outputTokens {
                LabeledContent("Input tokens", value: input.formatted())
                if let cached = run.usage.cachedInputTokens, cached > 0 {
                    LabeledContent("Cached input", value: cached.formatted()).foregroundStyle(.mutedInk)
                }
                LabeledContent("Output tokens", value: output.formatted())
            } else {
                Text("Token counts unavailable for this run.").foregroundStyle(.mutedInk)
            }
            if let price = run.usage.estimatedCostUSD {
                LabeledContent("Estimated API cost", value: price.agentDollars)
            }
        }.monospacedDigit().panel()
    }

    private func saveNote() {
        var note = Note(title: run.title, body: run.output)
        note.origin = "Agent · \(run.agent)"
        note.taskID = task?.id
        note.links = run.noteIDs.filter { model.item(Note.self, id: $0) != nil }
        if model.save(note) {
            model.go(.library, id: note.id)
            model.toast("Saved to Library")
        }
    }

    private func createTask() {
        var result = WorkItem(title: run.title)
        result.notes = run.output
        result.projectID = task?.projectID
        model.modal = .task(result, isNew: true)
    }
}

struct AgentSteps: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let task: WorkItem
    let steps: [String]
    @State private var selected = Set<String>()
    @State private var error: String?

    private var choices: [String] {
        let existing = Set(task.steps.map { $0.title.lowercased() })
        return steps.filter { !existing.contains($0.lowercased()) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Add task steps").font(.title2.bold())
            Text(task.title).lineLimit(2).foregroundStyle(.mutedInk)
            if choices.isEmpty { Text("These steps are already on the task.") }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(choices, id: \.self) { step in
                            Toggle(isOn: Binding(get: { selected.contains(step) }, set: {
                                if $0 { selected.insert(step) } else { selected.remove(step) }
                            })) {
                                Text(step).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 260)
            }
            if let error { Text(error).foregroundStyle(.coral) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add \(selected.count)") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(selected.isEmpty)
            }
        }.padding(24).frame(width: 470).onAppear { selected = Set(choices) }
    }

    private func save() {
        do {
            let added = try model.db.transaction {
                guard var fresh = try model.db.get(WorkItem.self, id: task.id) else {
                    throw DaymarkError("This task was removed.")
                }
                let existing = Set(fresh.steps.map { $0.title.lowercased() })
                let additions = choices.filter { selected.contains($0) && !existing.contains($0.lowercased()) }
                fresh.steps.append(contentsOf: additions.map(Step.init(title:)))
                try model.db.save(fresh)
                return additions.count
            }
            model.reload()
            model.toast("Added \(added) steps")
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

extension Double {
    var agentDollars: String {
        if self > 0 && self < 0.0001 { return "<$0.0001" }
        return formatted(.currency(code: "USD").precision(.fractionLength(2...4)))
    }
}
