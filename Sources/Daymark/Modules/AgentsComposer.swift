import SwiftUI
import DaymarkCore

struct AgentComposer: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AgentRequest
    @State private var error: String?
    @State private var adding: AgentProfile?
    @State private var choosingTask = false
    @State private var choosingNote = false
    @State private var preview = false
    @State private var playbooks = false
    @State private var previous: AgentRequest?
    @State private var submitted = false
    @State private var history: AgentThreadContext?
    @State private var reviewed: AgentRequestReview?
    private let offersBriefing: Bool
    @State private var memoryOptions: AgentMemoryOptions?
    @State private var includeMemory = true
    @State private var reviewSession = false
    @State private var approvedSession: AgentRequestReview?
    @FocusState private var focus: Bool

    /// Only normal sessions opt in. Existing fixed-payload entry points,
    /// including other modules’ reviewed drafts, keep their original bytes.
    init(draft: AgentRequest, offersBriefing: Bool = false) {
        _draft = State(initialValue: draft)
        self.offersBriefing = offersBriefing
    }
    private var briefing: Bool { includeMemory && memoryOptions?.approved == true }
    private var profiles: [AgentProfile] { model.items(AgentProfile.self) }
    private var selected: AgentProfile? { profiles.first { $0.id == draft.profileID } }
    private var missingContext: Bool {
        (draft.taskID != nil && !model.enabled(.tasks)) || (!draft.noteIDs.isEmpty && !model.enabled(.library))
    }
    private var valid: Bool {
        !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            draft.prompt.count <= AgentService.promptLimit && selected != nil && !submitted && !missingContext &&
            (draft.parentRunID == nil || history != nil) && model.enabled(.agents)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: memoryOptions == nil ? 14 : 10) {
            HStack {
                Text(draft.parentRunID == nil ? "New run" : "Follow up").font(.title2.bold())
                Spacer()
                if let previous {
                    Button("Restore prompt") {
                        draft.prompt = previous.prompt
                        draft.role = previous.role
                        self.previous = nil
                    }.help("Restore the previous prompt and role")
                }
                Button("Playbooks", systemImage: "text.book.closed") { playbooks = true }
            }
            HStack(spacing: 10) {
                Picker("Role", selection: $draft.role) {
                    ForEach(AgentRole.allCases, id: \.self) { role in
                        Label(role.label, systemImage: role.symbol).tag(role)
                    }
                }.labelsHidden().frame(width: 155)
                if profiles.isEmpty {
                    AgentProviderMenu { adding = AgentProfile(provider: $0) }
                } else {
                    Picker("Connection", selection: $draft.profileID) {
                        Text("Choose a connection").tag(nil as UUID?)
                        ForEach(profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }.labelsHidden().lineLimit(1)
                    AgentProviderMenu(compact: true) { adding = AgentProfile(provider: $0) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $draft.prompt)
                    .font(.system(size: 14)).scrollContentBackground(.hidden).focused($focus)
                    .padding(10).frame(height: 110)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(focus ? Color.brand : .line))
                    .accessibilityLabel("Your request")
                if draft.prompt.isEmpty {
                    Button {
                        draft.prompt = draft.role.example
                        focus = true
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            InfoTag("Try", symbol: "lightbulb", dense: true)
                            Text(draft.role.example).foregroundStyle(.mutedInk).lineLimit(2).multilineTextAlignment(.leading)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12)).help("Use this request")
                }
                if draft.prompt.count > AgentService.promptLimit {
                    Text("Shorten your request to \(AgentService.promptLimit.formatted()) characters.")
                        .font(.system(size: 12)).foregroundStyle(.coral)
                }
            }
            if draft.parentRunID != nil {
                AgentHistoryControl(history: history, limit: $draft.historyLimit) {
                    draft.historyLimit = nil
                    draft.parentRunID = nil
                }
            }
            if model.enabled(.tasks) || model.enabled(.library) || missingContext {
                contextPicker
            }
            if let memoryOptions {
                AgentMemoryControl(options: memoryOptions, include: $includeMemory)
            }
            if let selected {
                HStack(spacing: 8) {
                    InfoTag(selected.modelLabel, symbol: "cpu", color: .iris, dense: true).layoutPriority(1)
                    Text("Daymark sends your request and selected context to \(selected.destination).")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minWidth: 228, alignment: .leading)
                }.font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if briefing {
                    Text("Review the evidence before sending.").font(.callout).foregroundStyle(.mutedInk)
                } else {
                    Button("Preview request") { review() }
                        .disabled(draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || missingContext)
                        .popover(isPresented: $preview) { requestPreview }
                }
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(briefing ? "Review request" : "Run", systemImage: briefing ? "doc.text.magnifyingglass" : "arrow.up.circle") {
                    if briefing { reviewSession = true }
                    else { submit(reviewed) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command).disabled(!valid)
                    .help(briefing ? "Review the message and evidence (⌘↩)" : "Run (⌘↩)")
            }
        }.padding(24).frame(width: 505)
            .onAppear {
                if draft.profileID == nil && profiles.count == 1 { draft.profileID = profiles.first?.id }
                focus = true
            }
            .onChange(of: draft) { reviewed = nil; error = nil }
            .onChange(of: draft.profileID, initial: true) { refreshMemory() }
            .onChange(of: draft.taskID) { refreshMemory() }
            .onChange(of: model.revision) { refreshMemory() }
            .onChange(of: includeMemory) { reviewed = nil; error = nil }
            .sheet(isPresented: $reviewSession, onDismiss: {
                guard let approvedSession else { return }
                self.approvedSession = nil
                submit(approvedSession)
            }) {
                if let memoryOptions {
                    AgentSessionPreview(draft: draft, options: memoryOptions) { approved in
                        approvedSession = approved
                        reviewSession = false
                    }
                }
            }
            .onChange(of: draft.parentRunID, initial: true) { updateHistory() }
            .onChange(of: model.stamp(AgentRun.self)) { updateHistory() }
            .sheet(isPresented: $playbooks) {
                PlaybookShelf(draft: draft) { request in
                    if !draft.prompt.isEmpty { previous = draft }
                    draft = request
                    playbooks = false
                }
            }
            .sheet(item: $adding) { profile in
                AgentConnectionEditor(profile: profile) { saved in
                    draft.profileID = saved.id
                }
            }
    }

    private func refreshMemory() {
        guard offersBriefing, let profile = draft.profileID else { memoryOptions = nil; return }
        do {
            memoryOptions = try AgentService(database: model.db).memoryOptions(profileID: profile, taskID: draft.taskID)
        } catch {
            memoryOptions = nil
            self.error = error.localizedDescription
        }
        if memoryOptions?.approved != true { reviewSession = false }
    }

    private func updateHistory() {
        guard let id = draft.parentRunID else { history = nil; return }
        history = try? AgentThreadContext(endingAt: id, historyLimit: AgentThreadContext.limit) {
            model.item(AgentRun.self, id: $0)
        }
    }

    private func review() {
        do {
            reviewed = try AgentService(database: model.db).review(draft)
            error = nil
            preview = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var requestPreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Message to the provider").font(.headline)
            if let reviewed {
                if let profile = reviewed.profile {
                    HStack(spacing: 7) {
                        InfoTag(profile.name, symbol: "person", color: .iris, dense: true)
                        Text(profile.destination).lineLimit(1).help(profile.destination)
                            .font(.callout).foregroundStyle(.mutedInk)
                    }
                }
                ScrollView {
                    Text(verbatim: reviewed.message).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(18).frame(width: 420, height: 330)
    }

    private var contextPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Text("Context").font(.system(size: 13, weight: .semibold))
                Spacer()
                if model.enabled(.tasks) {
                    Button(draft.taskID == nil ? "Add task" : "Change task", systemImage: "checklist") { choosingTask = true }
                        .popover(isPresented: $choosingTask) {
                            AgentContextList(draft: $draft, notes: false)
                        }
                }
                if model.enabled(.library) {
                    if draft.taskID != nil || !draft.noteIDs.isEmpty {
                        Menu("Related") { relatedNotes }.fixedSize().disabled(draft.noteIDs.count >= AgentService.noteLimit)
                    }
                    Button("Add notes", systemImage: "books.vertical") { choosingNote = true }
                        .popover(isPresented: $choosingNote) {
                            AgentContextList(draft: $draft, notes: true)
                        }
                }
            }
            let count = draft.noteIDs.count + (draft.taskID == nil ? 0 : 1)
            if count > 0 {
                ScrollView {
                    VStack(spacing: 4) {
                        if let id = draft.taskID {
                            HStack(spacing: 8) {
                                attached(model.enabled(.tasks) ? model.item(WorkItem.self, id: id)?.title : nil, symbol: "checklist") {
                                    draft.taskID = nil
                                }
                                if offersBriefing, let work = model.item(WorkItem.self, id: id),
                                   model.hasBefore(work, moment: .agent) {
                                    BeforeAgentCue(task: work).id(id)
                                }
                            }
                        }
                        ForEach(draft.noteIDs, id: \.self) { id in
                            attached(model.enabled(.library) ? model.item(Note.self, id: id)?.title : nil, symbol: "doc.text") {
                                draft.noteIDs.removeAll { $0 == id }
                            }
                        }
                    }
                }.frame(height: min(memoryOptions == nil ? 98 : 64, CGFloat(count) * 34 - 4))
            } else if draft.parentRunID == nil {
                Text("Only the request above will be shared.").font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
        }
    }

    @ViewBuilder private var relatedNotes: some View {
        let index = model.libraryIndex
        let suggestions = index.context(query: draft.prompt, taskID: draft.taskID, noteID: draft.noteIDs.first, limit: 10)
            .filter { !draft.noteIDs.contains($0.id) }
        if suggestions.isEmpty { Text("No linked notes") }
        ForEach(suggestions) { suggestion in
            Button(suggestion.title) {
                if draft.noteIDs.count < AgentService.noteLimit { draft.noteIDs.append(suggestion.id) }
            }.help(suggestion.reason)
        }
    }

    private func attached(_ text: String?, symbol: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.mutedInk)
            Text(text ?? "Remove this unavailable item before sending").lineLimit(1)
            Spacer(minLength: 0)
            IconButton("Remove from context", "xmark", action: remove)
        }.padding(.leading, 11).padding(.trailing, 2).frame(height: 30)
            .background(.wash, in: RoundedRectangle(cornerRadius: 8))
    }

    private func submit(_ review: AgentRequestReview?) {
        guard valid, briefing == (review?.memory != nil) else {
            if review?.memory != nil {
                error = "The request or its Memory access changed. Review it again before sending."
            }
            return
        }
        submitted = true
        let service = AgentService(database: model.db)
        do {
            let run = try service.prepare(draft, reviewed: review)
            model.reload()
            dismiss()
            model.go(.agents, id: run.id)
            Task { @MainActor in
                do {
                    let result = try await service.execute(run.id)
                    model.reload()
                    if model.selection != run.id && result.status != .cancelled {
                        model.toast("\(result.agent) run \(result.status.label.lowercased())")
                    }
                } catch {
                    model.reload()
                    if model.item(AgentRun.self, id: run.id)?.status != .cancelled { model.report(error) }
                }
            }
        } catch {
            submitted = false
            self.error = error.localizedDescription
        }
    }
}

struct AgentContextList: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @Binding var draft: AgentRequest
    let notes: Bool
    @State private var search = ""
    @State private var library: LibraryIndex?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(notes ? "Attach notes" : "Attach a task").font(.headline)
                Spacer()
                if notes {
                    Text("\(draft.noteIDs.count) of \(AgentService.noteLimit)").foregroundStyle(.mutedInk)
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            TextField(notes ? "Search notes" : "Search tasks", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if notes { noteRows } else { taskRows }
                }
            }
        }.padding(16).frame(width: 342, height: 325)
            .onAppear { if notes { library = model.libraryIndex } }
    }

    @ViewBuilder private var noteRows: some View {
        let results = search.isEmpty ? library?.notes ?? [] : library?.search(search) ?? []
        if results.isEmpty { Text("No notes found").foregroundStyle(.mutedInk) }
        ForEach(results) { note in
            let attached = draft.noteIDs.contains(note.id)
            row(note.title, detail: note.origin, selected: attached) {
                if attached { draft.noteIDs.removeAll { $0 == note.id } }
                else if draft.noteIDs.count < AgentService.noteLimit { draft.noteIDs.append(note.id) }
            }.disabled(!attached && draft.noteIDs.count >= AgentService.noteLimit)
        }
    }

    @ViewBuilder private var taskRows: some View {
        let results = model.tasks.filter { search.isEmpty || $0.title.localizedStandardContains(search) }
            .sorted(by: WorkItem.plannedOrder)
        if results.isEmpty { Text("No tasks found").foregroundStyle(.mutedInk) }
        ForEach(results) { task in
            let detail = task.isDone ? "Complete" : task.day?.formatted(date: .abbreviated, time: .omitted) ?? "Unscheduled"
            row(task.title, detail: detail, selected: draft.taskID == task.id) {
                draft.taskID = task.id
                dismiss()
            }
        }
    }

    private func row(_ title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.brand : .mutedInk)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).lineLimit(1)
                    Text(detail).lineLimit(1).font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
            }.frame(height: 43).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
