import SwiftUI
import DaymarkCore

enum MeetingTab: String, CaseIterable, Identifiable {
    case notes = "Notes", actions = "Actions", links = "Links"
    var id: String { rawValue }
}

struct MeetingEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MeetingDraft
    @State private var tab: MeetingTab
    @State private var preparing = false
    @State private var prep = MeetingPrep()
    @State private var actionTitle = ""
    @State private var tag = ""
    @State private var review: MeetingPlan?
    @State private var projectID: UUID?
    @State private var busy = false
    @State private var issue: String?
    @State private var discard = false
    @FocusState private var titleFocused: Bool
    private let initial: MeetingDraft
    private let reviewing: Bool

    init(draft: MeetingDraft, tab: MeetingTab = .notes, reviewing: Bool = false) {
        self.initial = draft
        self.reviewing = reviewing
        _tab = State(initialValue: tab)
        _draft = State(initialValue: draft)
    }

    private var dirty: Bool { draft != initial || !actionTitle.isEmpty || !tag.isEmpty || prep != MeetingPrep() }
    private var linkCount: Int {
        let links = draft.meeting.preparation
        let tasks = (draft.taskID == nil ? 0 : 1) + (links?.taskIDs.count ?? 0)
        let project = model.enabled(.projects) && links?.projectID != nil
        return draft.links.count + (model.enabled(.tasks) ? tasks : 0) + (project ? 1 : 0)
    }
    private var stale: Bool {
        guard let source = initial.original else { return false }
        return source != model.item(Note.self, id: source.id)
    }
    private var cleanTitle: String { draft.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var pending: Int {
        draft.pending.count + (actionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1)
    }
    private var canReview: Bool { pending > 0 && model.enabled(.tasks) }
    private var canSave: Bool {
        !cleanTitle.isEmpty && !draft.meeting.actions.contains {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if preparing {
                MeetingPrepView(draft: draft, input: $prep, back: { preparing = false }) { value in
                    draft = value
                    preparing = false
                    prep = MeetingPrep()
                    tab = .notes
                    titleFocused = cleanTitle.isEmpty
                }
            } else if let review {
                MeetingReview(plan: review, issue: issue, busy: busy,
                              back: { self.review = nil; issue = nil },
                              chooseProject: { prepare(project: $0) },
                              apply: { create, link in apply(review, creating: create, attaching: link) })
            } else {
                editorHeader
                switch tab {
                case .notes: MeetingSections(meeting: $draft.meeting)
                case .actions: MeetingActions(meeting: $draft.meeting, title: $actionTitle)
                case .links: MeetingReferences(draft: $draft, tag: $tag)
                }
                if stale {
                    MeetingIssue(text: "This note changed elsewhere. Keep your edits in a separate copy.")
                }
                if let issue { MeetingIssue(text: issue) }
                footer
            }
        }
        .padding(20).frame(width: 568, height: 504)
        .background(.canvas)
        .disabled(busy)
        .interactiveDismissDisabled(dirty || busy)
        .confirmationDialog("Discard changes to this meeting?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .onChange(of: draft.meeting.preparation?.projectID) { _, id in projectID = id }
        .onAppear {
            titleFocused = initial.original == nil && tab == .notes
            if model.enabled(.projects), let id = initial.meeting.preparation?.projectID,
               model.item(Project.self, id: id)?.archived == false { projectID = id }
            if reviewing && canReview { prepare(project: projectID) }
        }
    }

    private var editorHeader: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label(initial.original == nil ? "New meeting" : "Edit meeting", systemImage: "person.2")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.tide)
                Spacer()
                if tab == .notes && draft.meeting.preparation == nil &&
                    draft.meeting.agenda.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Prepare agenda…", systemImage: "list.clipboard") {
                        preparing = true
                        issue = nil
                    }
                    .keyboardShortcut("g", modifiers: [.command, .option])
                    .help("Build a timed agenda from a question and optional links (⌥⌘G)")
                }
                DatePicker("Meeting date", selection: $draft.meeting.day, displayedComponents: .date)
                    .labelsHidden().fixedSize()
            }
            TextField("Meeting title", text: $draft.title, axis: .vertical).lineLimit(1...3).fixedSize(horizontal: false, vertical: true)
                .textFieldStyle(.plain).font(.system(size: 19, weight: .semibold))
                .focused($titleFocused).accessibilityLabel("Meeting title")
            Picker("Meeting section", selection: $tab) {
                ForEach(MeetingTab.allCases) { section in
                    let count = section == .links ? linkCount
                        : section == .actions ? draft.meeting.actions.count : 0
                    Text(section.rawValue + (count > 0 ? "  \(count)" : "")).tag(section)
                }
            }
            .labelsHidden().pickerStyle(.segmented)
            .background {
                HStack {
                    Button("Notes") { tab = .notes }.keyboardShortcut("1")
                    Button("Actions") { tab = .actions }.keyboardShortcut("2")
                    Button("Links") { tab = .links }.keyboardShortcut("3")
                }.hidden()
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if busy { ProgressView().controlSize(.small) }
            else if draft.meeting.actions.contains(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                Button("Name or remove empty actions") { tab = .actions }.buttonStyle(.plain).foregroundStyle(.amber)
            } else if canReview {
                InfoTag("\(pending) unlinked", symbol: "circle.dashed", color: .tide)
            } else if !draft.meeting.actions.isEmpty && model.enabled(.tasks) {
                InfoTag("All linked", symbol: "checkmark", color: .good)
            }
            Spacer(minLength: 0)
            Button("Cancel") { if dirty { discard = true } else { dismiss() } }.keyboardShortcut(.cancelAction)
            if stale {
                Button("Save a copy") { save(copy: true) }.keyboardShortcut("s").buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            } else if canReview {
                Button("Save note") { save() }.keyboardShortcut("s").disabled(!canSave)
                    .help("Save the meeting without adding tasks (⌘S)")
                Button("Review tasks…") { prepare(project: projectID) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave).help("Choose which actions become tasks (⌘Return)")
            } else {
                Button("Save note") { save() }.keyboardShortcut("s").buttonStyle(.borderedProminent)
                    .disabled(!canSave).help("Save this note (⌘S)")
            }
        }.frame(height: 28)
    }

    /// Include the last text field even if it still has keyboard focus.
    private func flush() {
        draft.tags = TagInput.includingDraft(draft.tags, tag)
        tag = ""
        let text = actionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            draft.meeting.actions.append(MeetingAction(title: text))
            actionTitle = ""
        }
    }

    private func prepare(project selected: UUID?) {
        guard !busy, canSave, canReview else { return }
        let project = selected.flatMap { id in
            model.enabled(.projects) && model.item(Project.self, id: id)?.archived == false ? id : nil
        }
        flush()
        let service = MeetingService(database: model.db)
        let copy = draft
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                let plan = try await Task.detached { try service.preview(copy, projectID: project) }.value
                projectID = project
                review = plan
            } catch { failed(error) }
        }
    }

    private func save(copy: Bool = false) {
        guard !busy, canSave else { return }
        flush()
        let service = MeetingService(database: model.db)
        let edited = draft
        busy = true
        Task {
            defer { busy = false }
            do {
                let note = try await Task.detached {
                    try copy ? service.saveCopy(edited) : service.save(edited)
                }.value
                open(note)
                model.toast(copy ? "Meeting copy saved" : "Meeting saved")
            } catch { failed(error) }
        }
    }

    private func apply(_ plan: MeetingPlan, creating new: Set<UUID>, attaching existing: Set<UUID>) {
        guard !busy, model.enabled(.tasks) else { return }
        let service = MeetingService(database: model.db)
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached {
                    try service.apply(plan, creating: new, attaching: existing)
                }.value
                open(result.note)
                let count = new.count + existing.count
                model.toast(count == 1 ? "Meeting saved with one linked task" : "Meeting saved with \(count) linked tasks") { [weak model] in
                    model?.write { _ in try service.undo(result) }
                }
            } catch { failed(error) }
        }
    }

    private func open(_ note: Note) {
        model.reload()
        dismiss()
        model.go(.library, id: note.id)
    }

    private func failed(_ error: Error) {
        issue = error.localizedDescription
        model.reload()
    }
}

struct MeetingIssue: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
            .font(.system(size: 12)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
    }
}

private struct MeetingSections: View {
    @Binding var meeting: MeetingRecord
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("Agenda", symbol: "list.bullet", tint: .brand, placeholder: "What needs an answer?",
                        text: $meeting.agenda, lines: 2...7)
                section("Discussion", symbol: "text.alignleft", tint: .iris, placeholder: "Capture context or quotes…",
                        text: $meeting.discussion, lines: 3...18)
                section("Decisions", symbol: "checkmark.seal", tint: .good, placeholder: "What did you agree on?",
                        text: $meeting.decisions, lines: 2...9)
            }.padding(1)
        }.scrollIndicators(.never).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func section(_ label: String, symbol: String, tint: Color, placeholder: String,
                         text: Binding<String>, lines: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            TextField(placeholder, text: text, axis: .vertical).lineLimit(lines)
                .textFieldStyle(.plain).accessibilityLabel(label)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }
}
