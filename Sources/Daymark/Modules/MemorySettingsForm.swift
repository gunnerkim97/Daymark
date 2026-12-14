import SwiftUI
import DaymarkCore

struct MemorySettingsForm: View {
    private enum Section: String, CaseIterable {
        case sources = "Sources", model = "Embeddings", agents = "Agents & tools"
    }
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let saved: MemoryPolicy?
    @State private var draft: MemoryPolicy
    @State private var section: Section = .sources
    @State private var failed: String?
    @State private var busy = false
    @State private var proceed = false

    init(saved: MemoryPolicy?) {
        self.saved = saved
        var value = saved ?? MemoryPolicy()
        if !value.enabled {
            value.enabled = true
            if value.providers.isEmpty { value.providers = [.statements] }
        }
        _draft = State(initialValue: value)
    }
    private var profiles: [AgentProfile] { model.enabled(.agents) ? model.items(AgentProfile.self) : [] }
    private var first: Bool { saved?.enabled != true }
    private var label: String {
        if !draft.enabled { return "Turn off memory" }
        return first ? "Enable memory" : "Save changes"
    }

    var body: some View {
        MemorySheetFrame(first ? "Set up memory" : "Memory settings", busy: busy, error: failed) {
            Picker("Settings", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            switch section {
            case .sources: sources
            case .model: embeddings
            case .agents: agents
            }
        } actions: {
            Button("Cancel") { dismiss() }
            Spacer()
            if draft.enabled && !draft.providers.isEmpty {
                Text(draft.providers.count == 1 ? "1 source type" : "\(draft.providers.count) source types").font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
            }
            Button(label) { validate() }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled((draft.enabled && draft.providers.isEmpty) || draft == saved)
        }
        .onChange(of: draft.embedding) { draft.indexOnLoopback = false }
        .onChange(of: draft.allowTools) { if !draft.allowTools { draft.allowProposals = false } }
        .onChange(of: draft.providers) {
            if !draft.providers.contains(.statements) { draft.allowProposals = false }
        }
        .alert("Apply these memory settings?", isPresented: $proceed) {
            Button("Cancel", role: .cancel) {}
            Button(label, role: draft.enabled ? nil : .destructive) { save() }
        } message: { Text(confirmation) }
    }

    private var confirmation: String {
        var details = [String]()
        if !first { details.append("This clears retrieval history and cached vectors. Your original records and corrections stay on this Mac.") }
        if draft.enabled {
            details.append("Memory will index the selected sources when this window closes.")
            if draft.indexOnLoopback {
                details.append("The service at \(draft.embedding.service.endpoint) can receive indexed passages and search queries automatically. It may log or forward them.")
            }
            if draft.allowTools {
                details.append(draft.toolProjectID == nil ?
                    "Clients with memory tools can read evidence across all selected sources." :
                    "Clients with memory tools can read evidence in the selected project.")
            }
        }
        return details.joined(separator: "\n\n")
    }

    @ViewBuilder private var sources: some View {
        if !first {
            Toggle("Enable memory", isOn: $draft.enabled).toggleStyle(.switch)
        }
        if draft.enabled {
            Text("Select what to index").font(.headline)
            Text("Daymark follows future edits to the categories you select. Choose private entries individually in Sources. Disabled modules stay out of the index.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            sourceGrid([.statements, .documents, .projects, .tasks, .library, .research,
                        .decisions, .meetings, .focus, .reflections, .plans, .routines, .playbooks, .goals])
            if draft.providers.contains(.goals) {
                Text("Goal plans include the reason and target values. Check-ins, habit goals and mixed project scopes stay out.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            Text("Linked records need access to their task and project. A correction that uses an original name also needs access to its source.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            Label("Individual approval required", systemImage: "lock").font(.headline)
            sourceGrid([.diary, .sessions])
            Text("When an approved entry changes, its new version stays private until you approve it again.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        } else {
            MemoryNotice("Turning memory off removes the search index and retrieval history. Your source records and entries remain available if you turn it back on.", symbol: "power", color: .memoryInk)
        }
    }

    private func sourceGrid(_ choices: [MemoryProvider]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 12) {
            ForEach(choices) { provider in
                let available = ModuleID(rawValue: provider.requiredModule).map(model.enabled) ?? false
                Toggle(isOn: Binding(get: { draft.providers.contains(provider) }, set: { value in
                    if value { draft.providers.insert(provider) } else { draft.providers.remove(provider) }
                })) {
                    HStack(spacing: 5) {
                        Text(provider.label).lineLimit(2)
                        if !available { InfoTag("Off", color: .mutedInk, dense: true) }
                    }
                }
                .disabled(!available && !draft.providers.contains(provider))
                .help(available ? provider.label : "Enable the related module in Settings first.")
            }
        }.padding(13).background(.memoryInk.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
    }

    @ViewBuilder private var embeddings: some View {
        MemoryEmbeddingsEditor(settings: $draft.embedding, profiles: profiles)
        if draft.embedding.isLoopback && draft.embedding.service.credentialProfileID == nil {
            Toggle("Automatically send passages and searches to this local server", isOn: $draft.indexOnLoopback)
                .fixedSize(horizontal: false, vertical: true)
            Text("Only allow this for a service you control. A local address can still forward or store your text. Changing model settings removes permission.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
        if draft.embedding.usesNetwork && !draft.indexOnLoopback {
            MemoryNotice("Each batch needs a preview and approval. Use Review embedding batch in the Memory menu.", symbol: "hand.raised", color: .memoryInk)
        }
    }

    @ViewBuilder private var agents: some View {
        MemoryBudgetMenu(selection: $draft.budget)
        VStack(alignment: .leading, spacing: 12) {
            Text("New agent sessions").font(.headline)
            Toggle("Allow automatic briefings for approved destinations", isOn: $draft.autoBrief)
            Text("Approve each destination and project separately in Agents when starting a new run. Changing these settings requires a fresh approval.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Toggle("Offer a handoff when a run finishes", isOn: $draft.offerConsolidation)
        }.disabled(!model.enabled(.agents)).panel()
        VStack(alignment: .leading, spacing: 12) {
            Text("CLI and MCP").font(.headline)
            Toggle("Allow clients to read memory tools", isOn: $draft.allowTools)
            if draft.allowTools {
                Picker("Access", selection: $draft.toolProjectID) {
                    Text("All indexed sources").tag(nil as UUID?)
                    ForEach(availableProjects) { project in
                        Text(project.name).tag(Optional(project.id))
                    }
                    if let selected = draft.toolProjectID, !availableProjects.contains(where: { $0.id == selected }) {
                        Text("Unavailable project").tag(Optional(selected))
                    }
                }
                Toggle("Allow suggestions for review", isOn: $draft.allowProposals)
                    .disabled(!draft.providers.contains(.statements))
                if !draft.providers.contains(.statements) {
                    Text("Enable Memory entries to receive suggestions.").font(.caption).foregroundStyle(.mutedInk)
                }
                Text("Any client with access to the memory tools can read matching text and evidence. For MCP suggestions, choose the Memory preset with Propose access.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.panel()
        MemoryPriorityRemoval()
    }

    private var availableProjects: [Project] {
        guard draft.providers.contains(.projects), model.enabled(.projects) else { return [] }
        return model.projects.filter { !draft.exclusions.contains(.init($0)) }
    }
    private func validate() {
        failed = nil
        do {
            if draft.enabled {
                try draft.embedding.validate(profiles: profiles)
                if draft.embedding.provider == .localQwen && LocalQwen.status != .installed {
                    section = .model
                    throw DaymarkError("Install Qwen3 or choose another embedding model before saving.")
                }
                if draft.allowTools, let id = draft.toolProjectID, !availableProjects.contains(where: { $0.id == id }) {
                    throw DaymarkError("Choose an available project in Agents & tools, or turn off tool access.")
                }
            }
            if !first || draft.allowTools || draft.indexOnLoopback || draft.autoBrief { proceed = true }
            else { save() }
        } catch { failed = error.localizedDescription }
    }

    private func save() {
        let value = draft
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.memoryJob { try $0.configure(value) }
                model.reload()
                dismiss()
                model.toast(value.enabled ? "Saved memory settings" : "Memory is off")
            } catch { failed = error.localizedDescription }
        }
    }
}
