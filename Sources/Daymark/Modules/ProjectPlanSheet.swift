import SwiftUI
import DaymarkCore

/// All edits stay in the sheet. The agent composer is an explicit, separate
/// action. Only a reviewed plan may create a project or task records.
struct ProjectPlanSheet: View {
    private enum Stage: String, CaseIterable {
        case outline = "Outline", tasks = "Tasks", review = "Review"
    }
    private struct Input: Equatable {
        var text = ""
        var literal = false
    }
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var stage = Stage.outline
    @State private var name: String
    @State private var color = "teal"
    @State private var input: Input
    @State private var parsed: Input?
    @State private var draft = ProjectPlan(name: "")
    @State private var linkSource = false
    @State private var editing: UUID?
    @State private var preview: ProjectPlanService.Preview?
    @State private var agentRequest: AgentRequest?
    @State private var issue: String?
    @State private var replacing = false
    @State private var discard = false
    private let run: AgentRun?
    private let seed: ProjectPlanOutline.Seed?

    init(run: AgentRun? = nil) {
        let seed = run.map(ProjectPlanOutline.seed(from:))
        self.run = run
        self.seed = seed
        _name = State(initialValue: seed?.name ?? "")
        _input = State(initialValue: Input(text: seed?.outline ?? ""))
    }

    #if DEBUG
    /// For the renderer's temporary workspace. Does not create any records.
    static func fixture(_ model: Workspace, review: Bool = true) -> ProjectPlanSheet {
        var sheet = ProjectPlanSheet()
        let name = ProjectPlanInput.sampleName
        let input = Input(text: ProjectPlanInput.sampleText)
        guard var plan = try? ProjectPlanOutline.read(input.text, name: name), !plan.tasks.isEmpty else { return sheet }
        plan.color = "teal"
        plan.tasks[plan.tasks.count - 1].milestone = Planner().addingDays(7, to: model.now)
        guard let preview = try? ProjectPlanService(database: model.db).preview(plan) else { return sheet }
        sheet._name = State(initialValue: name)
        sheet._draft = State(initialValue: plan)
        sheet._input = State(initialValue: input)
        sheet._parsed = State(initialValue: input)
        sheet._preview = State(initialValue: review ? preview : nil)
        sheet._stage = State(initialValue: review ? Stage.review : Stage.tasks)
        return sheet
    }
    #endif

    private var service: ProjectPlanService { ProjectPlanService(database: model.db) }
    private var emptyName: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var emptyText: Bool { input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var dirty: Bool { parsed != nil || input.text != (seed?.outline ?? "") || name != (seed?.name ?? "") }
    private var enabled: Bool {
        model.enabled(.tasks) && model.enabled(.projects) && (run == nil || model.enabled(.agents))
    }

    private var disabledReason: String {
        if !model.enabled(.projects) { return "Enable Projects in Settings to continue." }
        if !model.enabled(.tasks) { return "Enable Tasks in Settings to continue." }
        return "Enable Agents in Settings to continue from this answer."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            if !enabled {
                EmptyPanel("Plan unavailable", symbol: "folder", message: disabledReason)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch stage {
                case .outline:
                    ProjectPlanInput(name: $name, color: $color, text: $input.text, literal: $input.literal,
                                     link: $linkSource, source: run?.agent, message: seed?.message, canAsk: parsed == nil, ask: prepareRequest)
                case .tasks:
                    ProjectPlanTasks(plan: $draft, editing: $editing)
                case .review:
                    if let preview {
                        ProjectPlanReview(preview: preview) { number in
                            editing = draft.tasks[number - 1].id
                            back()
                        }
                    }
                }
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true).lineLimit(3)
            }
            Divider()
            actions
        }.padding(20).frame(width: 578, height: 512).foregroundStyle(.ink)
            .interactiveDismissDisabled(dirty)
            .onChange(of: name) { _, _ in issue = nil }
            .onChange(of: input) { _, _ in issue = nil }
            .onChange(of: draft) { _, _ in issue = nil }
            .sheet(isPresented: Binding(get: { agentRequest != nil }, set: { if !$0 { agentRequest = nil } })) {
                if let agentRequest { AgentComposer(draft: agentRequest) }
            }
            .confirmationDialog("Replace the edited task list?", isPresented: $replacing, titleVisibility: .visible) {
                Button("Use new outline", role: .destructive) { parse() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This will replace the estimates, links and milestones you edited in this draft.") }
            .confirmationDialog("Discard this project plan?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard draft", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            } message: { Text("The draft has not been saved.") }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.badge.plus").font(.system(size: 17, weight: .medium)).foregroundStyle(Color.project(color))
            Text("Plan a project").font(.system(size: 18, weight: .semibold)).fixedSize()
            Spacer()
            ForEach(Array(Stage.allCases.enumerated()), id: \.element) { index, page in
                HStack(spacing: 5) {
                    Text("\(index + 1)").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(stage == page ? Color.paper : .mutedInk)
                        .frame(width: 17, height: 17).background(stage == page ? Color.brand : .wash, in: Circle())
                    Text(page.rawValue).font(.system(size: 12, weight: stage == page ? .semibold : .regular))
                        .foregroundStyle(stage == page ? Color.brand : .mutedInk)
                }.accessibilityElement(children: .combine).accessibilityAddTraits(stage == page ? .isSelected : [])
            }
        }.frame(height: 27)
    }

    private var actions: some View {
        HStack {
            if stage != .outline {
                Button("Back", systemImage: "chevron.left", action: back).keyboardShortcut("[", modifiers: .command)
            }
            Spacer()
            Button("Cancel") { if dirty { discard = true } else { dismiss() } }.keyboardShortcut(.cancelAction)
            if enabled {
                switch stage {
                case .outline:
                    Button("Edit tasks") {
                        if let parsed, parsed != input { replacing = true } else { parse() }
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                        .disabled(emptyName || emptyText).help("Edit tasks (⌘Return)")
                case .tasks:
                    Button("Review plan", action: review).buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command).disabled(draft.tasks.isEmpty).help("Review plan (⌘Return)")
                case .review:
                    Button("Create project", action: apply).buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command)
                        .help("Create project after review (⌘S)")
                }
            }
        }
    }

    private func prepareRequest() {
        do {
            guard model.enabled(.agents), run == nil, emptyText, parsed == nil else {
                throw DaymarkError("Keep editing the outline, or start a separate request in Agents.")
            }
            agentRequest = try ProjectPlanOutline.request(for: name)
        } catch { issue = error.localizedDescription }
    }

    private func parse() {
        do {
            if input != parsed {
                var plan = try ProjectPlanOutline.read(input.text, name: name, literal: input.literal)
                if let run { try plan.attach(run) }
                draft = plan
                parsed = input
            }
            draft.name = name
            draft.color = color
            draft.linkSource = linkSource
            editing = nil
            issue = nil
            stage = .tasks
        } catch { issue = error.localizedDescription }
    }

    private func review() {
        do {
            preview = try service.preview(draft)
            issue = nil
            stage = .review
        } catch { issue = error.localizedDescription }
    }

    private func back() {
        issue = nil
        stage = stage == .review ? .tasks : .outline
        preview = nil
    }

    private func apply() {
        guard enabled, stage == .review, let preview else { return }
        do {
            let receipt = try service.apply(preview)
            model.reload()
            dismiss()
            model.go(.projects, id: receipt.project.id, date: receipt.project.milestones?.map(\.day).min())
            model.toast(receipt.tasks.count == 1 ? "Created project and 1 task" : "Created project and \(receipt.tasks.count) tasks") { [weak model] in
                guard let model else { return }
                if model.write({ database in
                    try Self.checkPins(for: receipt.project.id, in: database)
                    try ProjectPlanService(database: database).undo(receipt)
                }),
                   model.page == .projects, model.selection == receipt.project.id {
                    model.go(.projects)
                }
            }
        } catch {
            model.reload()
            issue = error.localizedDescription
        }
    }

    // Pins belong to the app, so check them inside the same write transaction
    // as the shared core checks for task links, saved views and newer edits.
    static func checkPins(for project: UUID, in database: Database) throws {
        let item = BoardItem(.projects, project)
        func includes(_ pins: [WidgetPin]?) -> Bool { pins?.contains(where: { $0.item == item }) == true }
        guard try !database.all(Preferences.self).contains(where: { includes($0.pins) }),
              try !database.all(DashboardLayout.self).contains(where: { includes($0.pins) }) else {
            throw DaymarkError("A dashboard layout links to this project. The project and its tasks were kept.")
        }
    }
}
