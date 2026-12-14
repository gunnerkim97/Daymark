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
    @State private var conversation = false
    @State private var comparison: AnswerComparisonGroup?
    @Environment(\.narrowPage) private var narrow

    private var task: WorkItem? {
        guard model.enabled(.tasks), let id = run.taskID else { return nil }
        return model.item(WorkItem.self, id: id)
    }

    var body: some View {
        if let comparison {
            AnswerComparisonPage(group: comparison, origin: "Run") { self.comparison = nil }
        } else if conversation, let thread = AgentThread(runs: model.items(AgentRun.self), containing: run.id) {
            AgentThreadReader(thread: thread, origin: run.id, close: { conversation = false },
                              open: { id in
                                  conversation = false
                                  if id != run.id { model.go(.agents, id: id) }
                              }, reply: followUp)
        } else {
            detail
        }
    }

    private func followUp(_ answer: AgentRun) {
        guard model.enabled(.agents), answer.status == .completed, !answer.output.isEmpty else { return }
        var next = answer.request
        next.prompt = ""
        next.parentRunID = answer.id
        if let id = next.taskID, !model.enabled(.tasks) || model.item(WorkItem.self, id: id) == nil {
            next.taskID = nil
        }
        if !model.enabled(.library) { next.noteIDs = [] }
        retry(next)
    }

    private var detail: some View {
        let replies = model.items(AgentRun.self).filter { $0.parentRunID == run.id }
        return VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Button("Runs", systemImage: "chevron.left", action: back)
                IconButton("Copy link to this run", "link") { model.copyLink(.record(.run, run.id)) }
                if run.parentRunID != nil || !replies.isEmpty {
                    if narrow {
                        IconButton("Conversation", "bubble.left.and.bubble.right") { conversation = true }
                    } else {
                        Button("Conversation", systemImage: "bubble.left.and.bubble.right") { conversation = true }
                    }
                }
                Spacer(minLength: 0)
                if !run.status.isTerminal {
                    Button(run.provider == .external ? "Stop tracking" : "Cancel run", systemImage: "stop.circle") {
                        model.write { db in try AgentService(database: db).cancel(run.id) }
                    }.help(run.provider == .external ? "Stop receiving updates. The external process will keep running." : "Cancel run")
                } else {
                    if run.status == .completed && !run.output.isEmpty {
                        Button("Follow up", systemImage: "arrowshape.turn.up.left") {
                            followUp(run)
                        }.buttonStyle(.borderedProminent)
                    }
                    if run.provider != .external && run.comparison == nil && run.maskedDraft != true && run.diaryAssist != true && !run.reviewedMemoryRun {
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
                        Button { model.go(.agents, id: id) } label: {
                            HStack {
                                InfoTag("In reply to", symbol: "arrow.turn.up.left", color: .mutedInk)
                                Text(parent.title)
                            }
                        }
                            .lineLimit(1).buttonStyle(.plain).foregroundStyle(.brand)
                    }
                    if run.memoryAnswer == true {
                        Label("The question, quotes and answer stay out of agent history. Run a search in Memory to ask again.",
                              systemImage: "text.bubble")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                    }
                    if run.memoryExtraction == true {
                        Label("Memory keeps the passages and reply out of agent history. Review any saved suggestions in Memory.",
                              systemImage: "text.quote")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                    }
                    if run.diaryAssist == true {
                        Label("Diary keeps the request and suggestions out of agent history. Only status and usage are recorded here.",
                              systemImage: "book.closed")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                    }
                    if run.maskedDraft == true {
                        HStack {
                            Label("This run contains a masked draft. Only the open draft can restore its details.",
                                  systemImage: "lock.doc")
                                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 12)
                            if model.enabled(.drafts), model.privateDraft.runID == run.id {
                                Button("Review draft") { model.go(.drafts) }
                            }
                        }.panel(padding: 12)
                    }
                    AgentMemoryDetail(run: run)
                    if !run.output.isEmpty { result }
                    if let receipt = run.comparison {
                        AnswerComparisonSources(receipt: receipt, prompt: run.prompt) { comparison = $0 }
                    }
                    if let activity = run.activity, activity.count > 1 { AgentActivityHistory(entries: activity) }
                    if !run.prompt.isEmpty || task != nil || !run.noteIDs.isEmpty { context }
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
                    OpenWorkspaceMap(.run, run.id).buttonStyle(.link)
                }.padding(.bottom, 8)
            }
        }
        .alert("Delete this run?", isPresented: $delete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { if model.remove(run) { back() } }
        } message: {
            if model.items(AgentRun.self).contains(where: { $0.comparison?.references.contains { $0.runID == run.id } == true }) {
                Text("This result and usage will be removed. Reviewed passages remain in synthesis requests. Saved notes, tasks and replies stay available.")
            } else if replies.isEmpty {
                Text("Its result and usage will be removed from your history. Saved notes and tasks will stay.")
            } else {
                Text("Its result and usage will be removed. Replies stay available but lose access to earlier history through this run. Saved notes and tasks will stay.")
            }
        }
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
                if let name = run.teamMemberName { InfoTag(name, symbol: "person.fill") }
                if run.provider != .external {
                    InfoTag(run.role.label, symbol: run.role.symbol, color: .iris)
                }
                Text(run.agent).font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk).lineLimit(1)
                Spacer()
                AgentActivityLabel(status: run.status)
            }
            Text(run.title).font(.system(size: 18, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if run.status != .completed || run.output.isEmpty || run.provider == .external {
                Text(run.summary).foregroundStyle(run.status == .failed ? Color.coral : .ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack(spacing: 14) {
                Fact(label: "Created", value: run.createdAt.formatted(date: .abbreviated, time: .shortened), symbol: "calendar")
                Divider().frame(height: 28)
                if let end = run.finishedAt {
                    let seconds = max(0, Int(end.timeIntervalSince(run.startedAt ?? run.createdAt)))
                    Fact(label: "Duration", value: seconds == 0 ? "<1s" : Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)),
                         symbol: "timer")
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Elapsed", systemImage: "timer").font(.caption).foregroundStyle(.mutedInk)
                        HStack {
                            if run.status == .running || run.status == .queued { ProgressView().controlSize(.small) }
                            Text(run.startedAt ?? run.createdAt, style: .timer).font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !run.model.isEmpty {
                    Divider().frame(height: 28)
                    Fact(label: "Model", value: run.model, symbol: "cpu").help(run.model)
                }
            }.padding(.top, 4)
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
                        if model.enabled(.agents), model.enabled(.projects), model.enabled(.tasks),
                           !run.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Project plan…") { model.modal = .projectPlan(run) }
                        }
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
            ReadingView(text: run.output)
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
                LabeledContent("Destination") { Text(destination).textSelection(.enabled).lineLimit(2) }
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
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
        note.origin = "From \(run.agent)"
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

    private var canAdd: Bool { model.enabled(.agents) && model.enabled(.tasks) && !selected.isEmpty }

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
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!canAdd)
            }
        }.padding(24).frame(width: 470).onAppear { selected = Set(choices) }
    }

    private func save() {
        guard canAdd else { return }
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
