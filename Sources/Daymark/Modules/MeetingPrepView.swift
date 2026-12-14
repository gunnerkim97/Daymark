import SwiftUI
import DaymarkCore

struct MeetingPrepView: View {
    @EnvironmentObject private var model: Workspace
    let draft: MeetingDraft
    @Binding var input: MeetingPrep
    let back: () -> Void
    let accept: (MeetingDraft) -> Void
    @State private var plan: MeetingPrepPlan?
    @State private var issue: String?
    @State private var pendingProject: UUID?
    @State private var busy = false
    @FocusState private var focused: Bool

    private var selections: Int { input.taskIDs.count + input.noteIDs.count }
    private var enabled: Bool {
        (input.taskIDs.isEmpty || model.enabled(.tasks)) &&
        (input.projectID == nil || model.enabled(.projects))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(plan == nil ? "Prepare agenda" : "Review agenda").font(.system(size: 19, weight: .semibold))
                Spacer(minLength: 8)
                InfoTag(draft.meeting.day.formatted(date: .abbreviated, time: .omitted), symbol: "calendar", color: .tide)
                if plan != nil { InfoTag("\(input.minutes) min", symbol: "timer") }
            }
            if let plan {
                MeetingPrepTimeline(plan: plan)
            } else {
                question
                MeetingPrepChoices(input: $input, excluding: draft.id)
            }
            if let issue { MeetingIssue(text: issue) }
            else if !enabled { MeetingIssue(text: "A module was disabled. Clear the selection to continue.") }
            else {
                Label(plan == nil ? "Link local records without copying their contents into the agenda."
                                    : "You can edit the agenda before saving. No tasks will be created.",
                      systemImage: plan == nil ? "lock" : "pencil")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
            HStack(spacing: 12) {
                Button(plan == nil ? "Back to meeting" : "Change choices", systemImage: "chevron.left") {
                    if plan == nil { back() }
                    else { self.plan = nil; issue = nil }
                }.keyboardShortcut(.cancelAction).buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if let plan {
                    Button("Use agenda") { submit(reviewed: plan) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(!enabled).help("Insert the reviewed agenda in this draft (Return)")
                } else {
                    if selections > 0 || input.projectID != nil {
                        Button("Clear links") {
                            input.taskIDs = []
                            input.noteIDs = []
                            input.projectID = nil
                            issue = nil
                        }.help("Clear selections for this agenda only")
                    }
                    Button("Review agenda") { submit(reviewed: nil) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                        .disabled(!enabled || input.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Preview the agenda and links (⌘Return)")
                }
            }.frame(height: 28)
        }
        .disabled(busy)
        .onAppear { focused = input.question.isEmpty }
        .onChange(of: enabled) { _, value in if !value { plan = nil } }
        .confirmationDialog("Change project?", isPresented: Binding(
            get: { pendingProject != nil }, set: { if !$0 { pendingProject = nil } }
        ), titleVisibility: .visible, presenting: pendingProject) { id in
            Button("Change project") {
                input.taskIDs.removeAll { model.item(WorkItem.self, id: $0)?.projectID != id }
                input.projectID = id
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Tasks outside this project will be removed from the agenda selection. The tasks themselves stay unchanged.")
        }
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Decision question", systemImage: "questionmark.bubble")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.brand)
                Spacer()
                Picker("Length", selection: $input.minutes) {
                    ForEach([10, 15, 20, 25, 30, 45, 50, 60, 75, 90, 120, 180], id: \.self) { minutes in
                        Text("\(minutes) min").tag(minutes)
                    }
                }.frame(width: 142).help("Use a planned duration independent of Calendar")
            }
            TextField("Decision question", text: $input.question,
                      prompt: Text("What do we need to decide?").foregroundStyle(.mutedInk), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 15, weight: .medium)).focused($focused)
                .lineLimit(1...3).accessibilityLabel("Decision question")
                .padding(.vertical, 5).padding(.horizontal, 8)
                .background(.canvas, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Color.brand : .line).allowsHitTesting(false))
            if model.enabled(.projects) {
                Divider()
                HStack(spacing: 10) {
                    Label("Project", systemImage: "folder").foregroundStyle(.mutedInk)
                    Spacer(minLength: 6)
                    Picker("Project", selection: Binding(get: { input.projectID }, set: { project in
                        if let project, input.taskIDs.contains(where: { model.item(WorkItem.self, id: $0)?.projectID != project }) {
                            pendingProject = project
                        } else { input.projectID = project }
                    })) {
                        Text("No project").tag(UUID?.none)
                        ForEach(model.projects.filter { !$0.archived }) { project in
                            Text(project.name).tag(Optional(project.id))
                        }
                    }.labelsHidden().frame(maxWidth: 346, alignment: .trailing)
                        .help("Link a project and show its open tasks")
                }
            }
        }.panel(padding: 13)
    }

    /// Re-read the chosen records at insertion as well as at the later save.
    private func submit(reviewed: MeetingPrepPlan?) {
        guard !busy, enabled else { return }
        busy = true
        issue = nil
        let service = MeetingService(database: model.db)
        let request = input
        Task {
            defer { busy = false }
            do {
                let current = try await Task.detached { try service.prepareAgenda(request) }.value
                guard let reviewed else { plan = current; return }
                if current != reviewed {
                    plan = current
                    issue = "A linked record changed. Check the updated agenda before using it."
                } else {
                    accept(try current.inserting(into: draft))
                }
            } catch {
                issue = error.localizedDescription
                plan = nil
                model.reload()
            }
        }
    }
}

struct MeetingPrepTimeline: View {
    let plan: MeetingPrepPlan
    private struct Source: Identifiable { let id: WorkReference }
    @State private var source: Source?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                if let project = plan.project {
                    InfoTag(project.name, symbol: "folder", color: .project(project.tint))
                }
                ForEach(plan.slots) { slot in
                    let tint: Color = switch slot.kind {
                    case .question: .brand
                    case .background: .iris
                    case .work: .tide
                    case .wrap: .good
                    }
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            Text("\(slot.minutes)").font(.system(size: 17, weight: .semibold)).monospacedDigit()
                            Text("min").font(.caption)
                        }
                        .foregroundStyle(tint).frame(width: 44, height: 42)
                        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityElement(children: .ignore).accessibilityLabel("\(slot.minutes) minutes")
                        VStack(alignment: .leading, spacing: 7) {
                            Text(slot.prompt).font(.system(size: slot.kind == .question ? 15 : 13,
                                                           weight: slot.kind == .question ? .semibold : .medium))
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            if slot.kind == .work {
                                TagFlow {
                                    ForEach(plan.tasks) { item in
                                        Button { source = Source(id: WorkReference(.task, item.id)) } label: {
                                            InfoTag(item.title, symbol: "checklist", color: .tide, dense: true)
                                        }.buttonStyle(.plain).accessibilityLabel("Preview task " + item.title)
                                    }
                                }
                            }
                            if slot.kind == .background {
                                TagFlow {
                                    ForEach(plan.notes) { note in
                                        Button { source = Source(id: WorkReference(.note, note.id)) } label: {
                                            InfoTag(note.title, symbol: note.decision == nil ? "doc.text" : "checkmark.seal",
                                                    color: note.decision == nil ? .iris : .good, dense: true)
                                        }.buttonStyle(.plain).accessibilityLabel("Preview " + note.title)
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                    }.panel(padding: 11)
                        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
                            slot.kind == .question ? Color.brand.opacity(0.45) : Color.clear))
                }
            }.padding(1)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .popover(item: $source) { item in
            let key = item.id
            VStack(alignment: .leading, spacing: 9) {
                if key.kind == .task, let task = plan.tasks.first(where: { $0.id == key.id }) {
                    TagFlow {
                        InfoTag(task.progressLabel, symbol: "checklist", color: .tide)
                        if let due = task.deadline {
                            InfoTag("Due " + due.formatted(date: .abbreviated, time: .omitted), symbol: "flag", color: .mutedInk)
                        }
                    }
                    snippet(task.title, task.notes)
                } else if let note = plan.notes.first(where: { $0.id == key.id }) {
                    if let decision = note.decision {
                        TagFlow {
                            InfoTag(decision.topic, symbol: "checkmark.seal", color: .good)
                            InfoTag("Version \(decision.number)", color: .mutedInk)
                        }
                    } else { InfoTag(note.origin, symbol: "doc.text", color: .iris) }
                    snippet(note.title, note.body)
                }
            }.padding(16).frame(width: 342, alignment: .leading)
        }
    }

    private func snippet(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline).lineLimit(3)
            if !text.isEmpty {
                Text(verbatim: String(text.prefix(640))).lineLimit(10).lineSpacing(3)
            }
        }.textSelection(.enabled)
    }
}
