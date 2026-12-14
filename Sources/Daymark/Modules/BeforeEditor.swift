import DaymarkCore
import SwiftUI

struct BeforeEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let topic: BeforeTopic?
    @State private var task: WorkItem?
    @State private var query = ""
    @State private var moment: BeforeMoment
    @State private var condition: BeforeCondition?
    @State private var personal: String
    @State private var memory: Bool
    @State private var choices: [BeforePassage] = []
    @State private var selection: BeforePassage?
    @State private var offset = 0
    @State private var more: Int?
    @State private var asked = false
    @State private var review: BeforeService.Preview?
    @State private var sourceDeadline: Date?
    @State private var issue: String?
    @State private var busy = false
    @State private var saving = false
    @State private var revision: Int?
    @FocusState private var focused: Bool

    init(task: WorkItem?, topic: BeforeTopic? = nil) {
        self.topic = topic
        _task = State(initialValue: task)
        _moment = State(initialValue: topic?.rule.moment ?? .focus)
        _condition = State(initialValue: topic?.rule.condition ?? task.map { .task($0.id) })
        if case let .personal(text) = topic?.rule.instruction {
            _personal = State(initialValue: text)
        } else {
            _personal = State(initialValue: "")
        }
        _memory = State(initialValue: topic?.rule.fromMemory == true)
    }

    private var projectName: String {
        if let id = task?.projectID, model.enabled(.projects) {
            return model.item(Project.self, id: id)?.name ?? "Project unavailable"
        }
        return "No project"
    }

    private var stale: Bool {
        guard model.beforeEnabled else { return true }
        if let topic, model.item(BeforeRule.self, id: topic.id) != topic.rule { return true }
        guard let task else { return false }
        if let id = task.projectID,
           !model.enabled(.projects) || model.item(Project.self, id: id)?.archived != false { return true }
        return task.isDone || model.item(WorkItem.self, id: task.id) != task
    }

    private var current: Bool {
        revision == model.revision && (sourceDeadline.map { Date() < $0 } ?? true)
    }

    private var enabledMoments: [BeforeMoment] {
        BeforeMoment.allCases.filter { model.enabled($0 == .focus ? .focus : .agents) }
    }

    private var title: String {
        if review != nil && current { return "Review matches" }
        if task == nil { return "Choose an open task" }
        return topic == nil ? "New check" : "Edit check"
    }

    private var valid: Bool {
        guard let task, let condition, condition.matches(task), enabledMoments.contains(moment) else { return false }
        if memory { return model.enabled(.memory) && selection != nil && current }
        return !personal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && personal.count <= 240
    }

    var body: some View {
        MemorySheetFrame(title, busy: busy, error: issue) {
            if stale {
                EmptyPanel("The task or rule changed", symbol: "arrow.clockwise",
                           message: "Reopen the current task or rule before saving.")
                    .frame(height: 140)
            } else if enabledMoments.isEmpty {
                Text("Enable Focus or Agents in Settings to choose when to show this check.")
            } else if current, let review {
                confirmation(review)
            } else if let task {
                form(task)
            } else {
                BeforePicker(query: $query, restrict: topic?.rule) { select($0) }
            }
        } actions: {
            if stale || enabledMoments.isEmpty {
                Button("Close") { dismiss() }
            } else if let review, current {
                Button("Back") { self.review = nil; issue = nil }
                Spacer()
                Button("Save check") { save(review) }.keyboardShortcut(.defaultAction)
            } else {
                if task != nil && topic == nil {
                    Button("Change task") { select(nil) }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                if task != nil {
                    Button("Review matches") { preview() }.disabled(!valid)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.frame(width: 508, height: 468).background(.canvas)
            .onAppear {
                if revision == nil { revision = model.revision }
                if !enabledMoments.contains(moment), let first = enabledMoments.first { moment = first }
                focused = task != nil && !memory
            }
            .onChange(of: model.revision) {
                guard !saving else { return }
                revision = model.revision
                if memory || review != nil {
                    resetSources()
                    issue = "The workspace changed. Review the latest matches before saving."
                }
            }
            .onChange(of: model.enabled(.memory)) {
                if memory {
                    resetSources()
                    if !model.enabled(.memory) { memory = false }
                }
            }
            .task(id: sourceDeadline) {
                guard let deadline = sourceDeadline else { return }
                do {
                    try await Task.sleep(for: .seconds(max(0, min(86_400, deadline.timeIntervalSinceNow))))
                    try Task.checkCancellation()
                    if !saving {
                        resetSources()
                        issue = "Review current evidence again before saving."
                    }
                } catch {}
            }
    }

    @ViewBuilder private func form(_ task: WorkItem) -> some View {
        let tags = BeforeCondition.tags(for: task)
        let all = [BeforeCondition.task(task.id)] + tags.map(BeforeCondition.tag) + (task.projectID == nil ? [] : [.project])
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: task.title).font(.headline).lineLimit(2).help(task.title)
            Label(projectName, systemImage: "folder")
                .font(.callout).foregroundStyle(.mutedInk).lineLimit(1).help(projectName)
        }
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 11) {
            GridRow {
                Text("When")
                Picker("When", selection: $moment) {
                    ForEach(enabledMoments) { Text($0 == .focus ? "Opening Focus" : "Preparing a request").tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }
            GridRow {
                Text("Applies to")
                Picker("Applies to", selection: $condition) {
                    ForEach(all, id: \.self) { item in
                        Text(verbatim: conditionTitle(item)).tag(Optional(item))
                    }
                }.labelsHidden().lineLimit(1)
            }
        }
        if model.enabled(.memory) {
            Picker("Instruction", selection: $memory) {
                Text("Personal check").tag(false)
                Text("Confirmed Memory").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            .onChange(of: memory) {
                resetSources()
                issue = nil
                focused = !memory
            }
        }
        if memory {
            sourcePicker
        } else {
            VStack(alignment: .leading, spacing: 7) {
                TextField("What should you remember?", text: $personal, axis: .vertical)
                    .lineLimit(2...4).textFieldStyle(.roundedBorder).focused($focused)
                    .onSubmit { if valid { preview() } }
                HStack(spacing: 9) {
                    Label("Saved in this workspace.", systemImage: "lock")
                    Spacer()
                    Text("\(personal.count) / 240").monospacedDigit()
                        .foregroundStyle(personal.count > 240 ? Color.coral : .mutedInk)
                }.font(.callout).foregroundStyle(.mutedInk)
            }
        }
    }

    private func conditionTitle(_ item: BeforeCondition) -> String {
        switch item {
        case .task: return "Only this task"
        case .project: return "Every open task in this project"
        case .tag(let value):
            return task?.projectID == nil ? "Unassigned tasks tagged #\(value)" : "Tasks tagged #\(value) in this project"
        }
    }

    @ViewBuilder private var sourcePicker: some View {
        if !model.enabled(.memory) || model.memoryPolicy?.enabled != true {
            Text("Memory is off. Use a personal check or enable sources in Memory.")
                .foregroundStyle(.mutedInk)
        } else if !asked || !current {
            Text("Choose a confirmed method or failed attempt for this project. The task and its source must be visible in Memory.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Button("Find confirmed sources", systemImage: "text.magnifyingglass") { load(0) }
        } else {
            if choices.isEmpty {
                Text("No eligible sources here. Confirm a method or failed attempt in Memory first.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(choices) { value in
                Button { selection = value } label: {
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: selection?.id == value.id ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selection?.id == value.id ? Color.beforeInk : .mutedInk)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: value.statement).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                            BeforeCitation(source: value)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                        .contentShape(Rectangle()).panel(padding: 10)
                }.buttonStyle(.plain).accessibilityAddTraits(selection?.id == value.id ? .isSelected : [])
            }
            HStack {
                if offset > 0 { Button("Previous") { load(max(0, offset - 30)) } }
                if let more { Button("More sources") { load(more) } }
            }
        }
    }

    @ViewBuilder private func confirmation(_ preview: BeforeService.Preview) -> some View {
        let plan = preview.topic
        BeforeCause(rule: plan.rule, project: plan.projectName)
        Text(verbatim: plan.text ?? "").font(.headline).fixedSize(horizontal: false, vertical: true)
        if let source = plan.passage { BeforeCitation(source: source) }
        if let rule = topic?.rule, rule.shareCounts || rule.hasResponses {
            let warning = rule.shareCounts
                ? (rule.hasResponses ? "Saving clears previous responses and turns off shared counts." :
                    "Saving turns off shared counts for this rule.")
                : "Saving clears previous responses to this rule."
            Text(warning).font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Matching open tasks").font(.headline)
                Spacer()
                Text(plan.matches.count.formatted()).monospacedDigit().fontWeight(.semibold).foregroundStyle(.beforeInk)
            }
            LazyVStack(spacing: 9) {
                ForEach(plan.matches) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Image(systemName: "checklist").foregroundStyle(.beforeInk)
                        Text(verbatim: row.task.title).lineLimit(2).help(row.task.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(row.task.day?.formatted(.dateTime.month().day()) ?? "Unplanned")
                            .font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                            .frame(width: 80, alignment: .trailing)
                    }
                }
            }
        }.panel(padding: 14)
        if case .task = plan.rule.condition {
            Text("Only this occurrence gets the check.").font(.callout).foregroundStyle(.mutedInk)
        } else {
            Text("Future matches get the check too. Each task has its own response.")
                .font(.callout).foregroundStyle(.mutedInk)
        }
    }

    private func resetSources() {
        review = nil
        choices = []
        selection = nil
        sourceDeadline = nil
        asked = false
        offset = 0
        more = nil
    }

    private func select(_ next: WorkItem?) {
        task = next
        issue = nil
        if let next {
            if let previous = topic?.rule.condition, previous.matches(next) { condition = previous }
            else { condition = .task(next.id) }
        }
        resetSources()
        focused = next != nil && !memory
    }

    private func load(_ page: Int) {
        guard let task, !busy else { return }
        busy = true
        issue = nil
        let db = model.db, version = model.revision
        Task {
            defer { busy = false }
            do {
                let values = try await Task.detached(priority: .userInitiated) {
                    try BeforeService(database: db).choices(for: task, offset: page)
                }.value
                guard model.revision == version, !stale, model.enabled(.memory) else { return }
                revision = version
                selection = nil
                asked = true
                choices = values.passages
                more = values.nextOffset
                offset = page
                sourceDeadline = values.validUntil
            } catch {
                issue = "Enable this task and its project in Memory. Check the source permissions and try again."
            }
        }
    }

    private func preview() {
        guard !busy, valid, let task, let condition else { return }
        let source: BeforeInstruction
        if memory, let value = selection { source = .memory(value.reference) }
        else { source = .personal(personal) }
        busy = true
        issue = nil
        let db = model.db, version = model.revision, trigger = moment, previous = topic?.rule
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try BeforeService(database: db).preview(task: task, condition: condition, moment: trigger,
                                                           instruction: source, replacing: previous)
                }.value
                guard model.revision == version, !stale, !memory || model.enabled(.memory) else { return }
                revision = version
                sourceDeadline = result.validUntil
                review = result
            } catch { issue = error.localizedDescription }
        }
    }

    private func save(_ value: BeforeService.Preview) {
        guard !busy, !stale, current else { return }
        saving = true
        busy = true
        issue = nil
        let database = model.db
        Task {
            do {
                let receipt = try await Task.detached(priority: .userInitiated) {
                    try BeforeService(database: database).save(value)
                }.value
                dismiss()
                model.beforeDone(receipt, topic == nil ? "Check saved" : "Check updated")
                if model.page == .before && model.selection == nil {
                    model.go(.before, id: value.topic.id, section: .beforeRules)
                }
            } catch {
                busy = false
                saving = false
                resetSources()
                model.reload()
                issue = error.localizedDescription
            }
        }
    }
}
