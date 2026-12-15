import SwiftUI

struct PocketQuickAdd: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var id = UUID()
    @State private var text = ""
    @State private var literal = false
    @State private var approvedProject: String?
    @State private var error: String?
    @State private var discard = false
    @State private var saving = false

    let today: Bool
    let projectID: UUID?
    let onSave: (WorkItem) -> Void

    init(today: Bool = false, projectID: UUID? = nil, onSave: @escaping (WorkItem) -> Void = { _ in }) {
        self.today = today
        self.projectID = projectID
        self.onSave = onSave
    }

    var body: some View {
        let draft = PocketQuickDraft(text, id: id, now: store.now, projects: store.projects,
                                     literal: literal, today: today, projectID: projectID)
        let empty = draft.task.title.isEmpty
        NavigationStack {
            Form {
                Section {
                    TextField("Type a task in English or Korean", text: $text, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.body.weight(.medium))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused)
                        .accessibilityLabel("Task")
                        .accessibilityIdentifier("quickAdd.input")
                    if !empty && (draft.parsed || literal || draft.problem != nil) {
                        Button(literal ? "Use shortcuts" : "Keep original text") {
                            literal.toggle()
                        }
                        .accessibilityIdentifier("quickAdd.literal")
                    }
                    if !empty { PocketQuickLayout(text: $text) }
                }
                if empty {
                    Section {
                        example("English", line: "Review proofs tomorrow at 3pm 45m #print", code: "en")
                        example("한국어", line: "교정본 검토 내일 오후 3시 45m #인쇄", code: "ko")
                    } header: {
                        Text("Try an example")
                    } footer: {
                        Text("Tap a line to preview it. Only Add task saves your work.")
                    }
                } else if let problem = draft.problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("quickAdd.problem")
                    }
                } else {
                    preview(draft)
                }
                shortcuts
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Quick add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if empty { dismiss() } else { discard = true } }
                        .confirmationDialog("Discard this task?", isPresented: $discard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add task") { save(draft) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(saving || draft.problem != nil ||
                                  (draft.createProject && approvedProject != draft.projectName))
                        .accessibilityIdentifier("quickAdd.save")
                }
            }
            .onAppear { focused = true }
            .onChange(of: text) { _, new in
                if new.isEmpty { literal = false }
            }
            .onChange(of: draft.createProject ? draft.projectName : nil) { approvedProject = nil }
            .alert("Couldn’t add task", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(!empty)
        .privacySensitive()
    }

    private func example(_ title: String, line: String, code: String) -> some View {
        Button {
            text = line
            focused = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.caption.weight(.semibold)).foregroundStyle(.tint)
                    Text(verbatim: line).font(.subheadline).foregroundStyle(.primary)
                }
                Spacer()
                Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
            }
            .padding(.vertical, 3).multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("quickAdd.example." + code)
    }

    private var shortcuts: some View {
        Section {
            DisclosureGroup("Shortcut guide") {
                LabeledContent("Day", value: "tomorrow  /  내일")
                LabeledContent("Start", value: "3pm  /  오후 3시")
                LabeledContent("Duration", value: "45m  /  45분")
                LabeledContent("Deadline", value: "due Friday  /  금요일까지")
                LabeledContent("Repeat", value: "every day  /  매일")
                LabeledContent("Project", value: "+Studio  /  +\"사진 일기\"")
                LabeledContent("Tags", value: "#proof  #교정")
                LabeledContent("High priority", value: "!!!")
                Text("To change dkssud to 안녕, open the keyboard choices and tap Use 안녕. You can undo before saving.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Use spaces between shortcuts. In 오후 3시 45분, the minutes set the start to 15:45. Use 45m for a 45-minute task.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func preview(_ draft: PocketQuickDraft) -> some View {
        let task = draft.task
        return Section("Preview") {
            Text(verbatim: task.title)
                .font(.headline).accessibilityIdentifier("quickAdd.preview.title")
            QuickSchedule(task: task, tasks: store.tasks).equatable()
            if let deadline = task.deadline {
                LabeledContent("Deadline", value: deadline.formatted(date: .abbreviated, time: .omitted))
            }
            if task.repetition != .never {
                LabeledContent("Repeat", value: task.repetition.rawValue.capitalized)
            }
            if task.priority > 0 {
                LabeledContent("Priority", value: ScheduleStyle.priorities[task.priority])
            }
            if let name = draft.projectName {
                if draft.createProject {
                    Toggle(isOn: .init(get: { approvedProject == name }, set: { approvedProject = $0 ? name : nil })) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Create project", systemImage: "folder.badge.plus")
                            Text(verbatim: name).font(.subheadline.weight(.medium))
                            Text("Turn this on or remove the project shortcut.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("quickAdd.createProject")
                } else {
                    LabeledContent("Project", value: name)
                }
            }
            if !task.tags.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(task.tags.indices, id: \.self) { index in
                            Text(verbatim: "#" + task.tags[index])
                                .font(.subheadline.weight(.medium)).foregroundStyle(.teal)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(.teal.opacity(0.12), in: Capsule())
                        }
                    }
                }.scrollIndicators(.hidden)
            }
        }
    }

    private func save(_ draft: PocketQuickDraft) {
        guard !saving else { return }
        saving = true
        do {
            let result = try store.saveQuickTask(draft, approvedProject: approvedProject)
            onSave(result)
            dismiss()
        } catch {
            saving = false
            approvedProject = nil
            self.error = error.localizedDescription
            store.attempt { try store.refresh() }
        }
    }
}

private struct QuickSchedule: View, Equatable {
    let task: WorkItem
    let tasks: [WorkItem]

    // Typing a title, tag or project after a start time should not rebuild
    // two days of planner blocks for every keystroke.
    static func == (left: Self, right: Self) -> Bool {
        let a = left.task, b = right.task
        return a.id == b.id && a.day == b.day && a.minute == b.minute &&
            a.duration == b.duration && a.deadline == b.deadline && left.tasks == right.tasks
    }

    var body: some View {
        let day = task.day.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Inbox"
        let time = task.minute.map(ScheduleStyle.time) ?? "Flexible"
        let duration = ScheduleStyle.duration(task.duration)
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    fact("Plan for", day)
                    Spacer(minLength: 0)
                    fact("Start", time)
                    Spacer(minLength: 0)
                    fact("Duration", duration)
                }
                VStack(spacing: 8) {
                    LabeledContent("Plan for", value: day)
                    LabeledContent("Start", value: time)
                    LabeledContent("Duration", value: duration)
                }
            }
            .monospacedDigit()
            if Planner().isLate(task) {
                Label("Scheduled past the deadline", systemImage: "flag.fill")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if let day = task.day, task.minute != nil,
               Planner().days(starting: day, count: 2, tasks: tasks + [task]).contains(where: { date in
                   date.blocks.contains { $0.id == task.id && $0.hasConflict }
               }) {
                Label("Overlaps another task", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold))
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }
}
