import SwiftUI
import DaymarkCore

struct HandoffDraft {
    let task: WorkItem
    let original: TaskHandoff?
    var next: String
    var stepID: UUID?
    var links: [TaskHandoff.Target]

    init(task: WorkItem, original: TaskHandoff? = nil) {
        self.task = task
        self.original = original
        next = original?.nextAction ?? ""
        stepID = original?.stepID
        links = original?.links.map(\.target) ?? []
    }
    var step: Step? { task.steps.first { $0.id == stepID } }
    var action: String { next.trimmingCharacters(in: .whitespacesAndNewlines) }
    var issue: String? {
        if action.count > TaskHandoff.textLimit { return "Keep your next action under \(TaskHandoff.textLimit + 1) characters." }
        if stepID != nil && step?.isDone != false { return "The previous step is finished or missing. Clear it or choose an open step." }
        return nil
    }
}

struct HandoffEditor: View {
    @EnvironmentObject private var model: Workspace
    @State private var draft: HandoffDraft
    @State private var choosing: Bool
    @State private var steps = false
    @State private var problem: String?
    @State private var saving = false
    @FocusState private var focus: Bool
    let cancel: () -> Void

    init(draft: HandoffDraft, choosing: Bool = false, cancel: @escaping () -> Void) {
        _draft = State(initialValue: draft)
        _choosing = State(initialValue: choosing)
        self.cancel = cancel
    }

    var body: some View {
        if choosing {
            HandoffLinkPicker(task: draft.task, selected: draft.links) {
                if let result = $0 { draft.links = result; problem = nil }
                choosing = false
            }
        } else if steps {
            HandoffSteps(task: draft.task, selected: draft.stepID, cancel: { steps = false }) {
                draft.stepID = $0.id
                steps = false
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Label(draft.original == nil ? "Bookmark task" : "Edit bookmark", systemImage: "bookmark.fill")
                        .font(.system(size: 18, weight: .semibold))
                    Spacer()
                    if draft.action.isEmpty, let cue = focusCue {
                        Button("Use focus note") { draft.next = cue }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }
                HStack(spacing: 8) {
                    Text(draft.task.title).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.mutedInk).lineLimit(1).help(draft.task.title)
                    HandoffProjectTag(id: draft.task.projectID)
                }
                actionCard
                if !draft.task.steps.isEmpty || draft.stepID != nil {
                    HStack(spacing: 9) {
                        Label("Checklist", systemImage: "checklist").foregroundStyle(.mutedInk).fixedSize()
                        if let step = draft.step {
                            Text(step.title).lineLimit(1).help(step.title)
                        } else if draft.stepID != nil {
                            Text("Step removed").foregroundStyle(.amber)
                        }
                        Spacer(minLength: 0)
                        if draft.stepID != nil {
                            IconButton("Clear this step from the bookmark", "xmark.circle") { draft.stepID = nil }
                        }
                        if draft.task.steps.contains(where: { !$0.isDone }) {
                            Button(draft.stepID == nil ? "Choose step…" : "Change…") { steps = true }
                        } else if draft.stepID == nil { InfoTag("All done", color: .good) }
                    }
                }
                HStack(spacing: 9) {
                    Text("Saved links").font(.headline)
                    InfoTag("\(draft.links.count) of \(TaskHandoff.linkLimit)", color: .mutedInk, dense: true)
                    Spacer(minLength: 0)
                    if TaskHandoff.Target.Kind.allCases.contains(where: { model.enabled($0.module) }) {
                        Button("Choose links…", systemImage: "link") { choosing = true }
                    }
                }
                if draft.links.isEmpty {
                    Text(linkHint).font(.callout).foregroundStyle(.mutedInk)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 12)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(draft.links) { target in
                                HandoffEditLink(target: target) {
                                    draft.links.removeAll { $0 == target }
                                    problem = nil
                                }
                            }
                        }.padding(.trailing, 2)
                    }
                }
                if let issue = draft.issue ?? problem {
                    Text(issue).font(.callout).foregroundStyle(.coral).lineLimit(3)
                }
                Divider()
                HStack {
                    Text("Your schedule and timer stay as they are.").font(.callout).foregroundStyle(.mutedInk)
                    Spacer()
                    Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                    Button("Save bookmark", action: save)
                        .keyboardShortcut("s", modifiers: .command).buttonStyle(.borderedProminent)
                        .disabled(draft.action.isEmpty || draft.issue != nil)
                }
            }.disabled(saving)
                .onAppear { focus = draft.next.isEmpty }
                .onChange(of: draft.next) { problem = nil }
                .interactiveDismissDisabled(saving)
        }
    }

    private var focusCue: String? {
        guard model.enabled(.focus),
              let note = model.items(FocusSession.self).lazy
                .filter({ $0.taskID == draft.task.id && $0.cue != nil })
                .max(by: { $0.startedAt < $1.startedAt })?.cue,
              note.count <= TaskHandoff.textLimit else { return nil }
        return note
    }

    private var linkHint: String {
        let modules = TaskHandoff.Target.Kind.allCases.filter { model.enabled($0.module) }
            .map { $0.module.title }
        return modules.isEmpty ? "Turn on Library, Research or Agents to add links."
            : "Optional links from " + modules.formatted(.list(type: .and)) + "."
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Next action").font(.callout.weight(.semibold)).foregroundStyle(.iris)
                Spacer()
                if let step = draft.step, !step.isDone, draft.action.isEmpty && step.title.count <= TaskHandoff.textLimit {
                    Button("Use selected step") { draft.next = step.title }
                        .buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
                }
                Text("\(draft.action.count)/\(TaskHandoff.textLimit)").font(.caption).monospacedDigit()
                    .foregroundStyle(draft.action.count > TaskHandoff.textLimit ? Color.coral : .mutedInk)
            }
            TextField("Where will you start next time?", text: $draft.next, axis: .vertical)
                .accessibilityLabel("Next action").font(.system(size: 15)).textFieldStyle(.plain)
                .lineLimit(2...3).focused($focus)
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(.paper, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focus ? Color.brand : .line, lineWidth: focus ? 1.5 : 1))
    }

    private func save() {
        guard !saving, model.enabled(.tasks), draft.issue == nil, !draft.action.isEmpty else { return }
        let service = HandoffService(database: model.db)
        let input = draft
        let hidden = Set(input.links.filter { !model.enabled($0.kind.module) })
        saving = true
        Task {
            defer { saving = false }
            do {
                let receipt = try await Task.detached(priority: .userInitiated) {
                    try service.save(task: input.task, replacing: input.original, next: input.next,
                                     step: input.stepID, targets: input.links, preserving: hidden)
                }.value
                model.finishBookmark(receipt)
            } catch {
                problem = error.localizedDescription
                model.reload()
            }
        }
    }
}

private struct HandoffEditLink: View {
    @EnvironmentObject private var model: Workspace
    let target: TaskHandoff.Target
    let remove: () -> Void
    @State private var title: String?
    @State private var checked = false
    private struct Input: Equatable {
        let revision: Int
        let target: TaskHandoff.Target
        let visible: Bool
    }

    var body: some View {
        let kind = target.kind
        let key = Input(revision: model.revision, target: target, visible: model.enabled(kind.module))
        HStack(spacing: 9) {
            InfoTag(kind.label, symbol: kind.symbol, color: kind.tint, dense: true).fixedSize()
            if !key.visible {
                Text("\(kind.module.title) is off").foregroundStyle(.mutedInk)
            } else if let title {
                Text(title).lineLimit(1).help(title)
            } else if checked {
                Text("Missing link").foregroundStyle(.amber)
            } else {
                Text("Checking…").foregroundStyle(.mutedInk)
            }
            Spacer(minLength: 0)
            IconButton("Remove \(kind.label.lowercased()) link", "minus.circle", action: remove)
        }.padding(.horizontal, 11).padding(.vertical, 3)
            .background(.paper, in: RoundedRectangle(cornerRadius: 10))
            .task(id: key) {
                guard key.visible else { title = nil; checked = false; return }
                let db = model.db
                let result: String? = await Task.detached(priority: .userInitiated) {
                    switch key.target.kind {
                    case .note: return try? db.get(Note.self, id: key.target.id)?.title
                    case .question: return try? db.get(ResearchQuestion.self, id: key.target.id)?.title
                    case .run: return try? db.get(AgentRun.self, id: key.target.id)?.title
                    }
                }.value
                guard !Task.isCancelled else { return }
                title = result
                checked = true
            }
    }
}
