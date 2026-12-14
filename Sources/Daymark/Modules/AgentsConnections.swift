import SwiftUI
import DaymarkCore

enum AgentProviderGroup: CaseIterable {
    case local, tool, api
    var title: String {
        switch self { case .local: return "Local servers"; case .tool: return "Coding tools"; case .api: return "API access" }
    }
    var symbol: String {
        switch self { case .local: return "desktopcomputer"; case .tool: return "terminal"; case .api: return "cloud" }
    }
    var tint: Color {
        switch self { case .local: return .tide; case .tool: return .iris; case .api: return .brand }
    }
    var providers: [AgentProvider] {
        switch self {
        case .local: return [.llamaCpp, .omlx, .lmStudio, .ollama]
        case .tool: return [.codex, .claude, .geminiCLI, .antigravity]
        case .api: return [.openAI, .anthropic, .gemini, .compatible]
        }
    }
}

struct AgentProviderMenu: View {
    var compact = false
    let choose: (AgentProvider) -> Void
    var body: some View {
        Menu {
            ForEach(AgentProviderGroup.allCases, id: \.self) { category in
                Section(category.title) {
                    ForEach(category.providers, id: \.self) { provider in
                        Button(provider.label, systemImage: category.symbol) { choose(provider) }
                    }
                }
            }
        } label: {
            if compact { Image(systemName: "plus") }
            else { Label("Connect", systemImage: "plus") }
        }.fixedSize().help("Add a connection").accessibilityLabel("Add a connection")
    }
}

struct AgentConnections: View {
    @EnvironmentObject private var model: Workspace
    @State private var history = false
    let profiles: [AgentProfile]
    let edit: (AgentProfile) -> Void

    var body: some View {
        if history {
            ConnectionHistoryPage { history = false }
        } else {
            settings
        }
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !profiles.isEmpty || model.items(AgentRun.self).contains(where: { $0.provider != .external && $0.profileID != nil }) {
                    VStack(spacing: 11) {
                    HStack {
                        Text(profiles.isEmpty ? "Past connections" : "Saved connections")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer(minLength: 8)
                        Button("History", systemImage: "chart.bar.xaxis") {
                            if model.enabled(.agents) { history = true }
                        }.help("Compare outcomes and typical times by connection and model")
                    }
                    if !profiles.isEmpty { Divider() }
                    ForEach(profiles) { profile in
                        if profile.id != profiles.first?.id { Divider() }
                        let category = AgentProviderGroup.allCases.first(where: { $0.providers.contains(profile.provider) }) ?? .api
                        Button { edit(profile) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: profile.provider.isCLI ? "terminal" : profile.provider.isLocal ? "desktopcomputer" : "cloud")
                                    .font(.system(size: 17)).foregroundStyle(category.tint).frame(width: 36, height: 36).background(category.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        Text(profile.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                        if profile.name != profile.provider.label { InfoTag(profile.provider.label, color: category.tint, dense: true) }
                                    }
                                    Text(profile.destination).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                                }
                                Spacer()
                                InfoTag(profile.modelLabel, symbol: "cpu", color: category.tint).truncationMode(.middle).frame(maxWidth: 215, alignment: .trailing)
                                if profile.hasKey { Image(systemName: "key").accessibilityLabel("Key saved") }
                                Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Edit \(profile.name)\n\(profile.modelLabel)\n\(profile.destination)")
                    }
                    }.panel()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(profiles.isEmpty ? "Choose a provider" : "Add another connection")
                        .font(.system(size: 15, weight: .semibold))
                    ForEach(AgentProviderGroup.allCases, id: \.self) { category in
                        if category != .local { Divider() }
                        group(category.title, category.providers)
                    }
                }.panel()
                AgentHookCard()
                Label("API keys stay in this Mac’s Keychain. Coding tools use their own sign-in.", systemImage: "lock")
                    .foregroundStyle(.mutedInk).font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 3)
            }.padding(.bottom, 8)
        }
    }

    private func group(_ title: String, _ choices: [AgentProvider]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).foregroundStyle(.mutedInk).font(.system(size: 12, weight: .medium))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { options(choices) }.frame(minWidth: 660)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                    options(choices)
                }
            }
        }
    }

    private func options(_ choices: [AgentProvider]) -> some View {
        ForEach(choices, id: \.self) { provider in
            Button {
                edit(AgentProfile(provider: provider))
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus").font(.caption).foregroundStyle(.brand)
                    Text(provider.label).lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity).frame(height: 33).padding(.horizontal, 12)
                    .background(.wash, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

struct AgentConnectionEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var profile: AgentProfile
    @State private var key = ""
    @State private var clearKey = false
    @State private var inputRate: String
    @State private var outputRate: String
    @State private var cachedRate: String
    @State private var showingPrices = false
    @State private var saving = false
    @State private var confirmRemoval = false
    @State private var error: String?
    @State private var models: [String] = []
    @State private var discovering: Task<Void, Never>?
    @State private var discoveryID = UUID()
    let saved: (AgentProfile) -> Void

    init(profile: AgentProfile, saved: @escaping (AgentProfile) -> Void) {
        _profile = State(initialValue: profile)
        _inputRate = State(initialValue: profile.inputPrice.map { String($0) } ?? "")
        _outputRate = State(initialValue: profile.outputPrice.map { String($0) } ?? "")
        _cachedRate = State(initialValue: profile.cachedPrice.map { String($0) } ?? "")
        self.saved = saved
    }

    private var existing: Bool { model.item(AgentProfile.self, id: profile.id) != nil }
    private var apiKey: String? { clearKey ? "" : key.isEmpty ? nil : key }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(existing ? "Edit connection" : "New connection").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Picker("Provider", selection: Binding(get: { profile.provider }, set: changeProvider)) {
                        ForEach(AgentProvider.allCases.filter { $0 != .external }, id: \.self) { provider in
                            Text(provider.label).tag(provider)
                        }
                    }.disabled(existing)
                    field("Connection name") { TextField("Name", text: $profile.name) }
                    if profile.provider.isCLI { cliFields } else { httpFields }
                    if profile.provider.offersGemini { geminiModels }
                    if !profile.provider.isCLI {
                        DisclosureGroup("Estimate cost", isExpanded: $showingPrices) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("USD per million tokens. Leave prices blank to track tokens only.")
                                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
                                HStack(spacing: 10) {
                                    field("Input") { TextField("USD", text: $inputRate) }
                                    field("Output") { TextField("USD", text: $outputRate) }
                                    field("Cached input") { TextField("Optional", text: $cachedRate) }
                                }
                            }.padding(.top, 8)
                        }
                    }
                }.padding(4).textFieldStyle(.roundedBorder).disabled(saving)
            }.frame(height: 344)
            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if existing {
                    Button("Remove…", role: .destructive) { confirmRemoval = true }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(discovering != nil)
            }.disabled(saving)
        }
        .padding(24).frame(width: 488)
        .interactiveDismissDisabled(saving)
        .onDisappear { stopDiscovery() }
        .onChange(of: profile.endpoint) { stopDiscovery() }
        .onChange(of: key) { stopDiscovery() }
        .onChange(of: clearKey) { stopDiscovery() }
        .alert("Remove this connection?", isPresented: $confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { remove() }
        } message: { Text("Its Keychain entry will be removed. Past runs stay in your history. Routines using this connection will need a new one.") }
    }

    @ViewBuilder private var cliFields: some View {
        let tool = profile.provider.executableURL
        Label(tool == nil ? "CLI not found" : "CLI installed", systemImage: tool == nil ? "exclamationmark.triangle" : "checkmark.circle")
            .foregroundStyle(tool == nil ? Color.amber : .good)
        if let tool {
            Text(tool.path).font(.system(size: 12, design: .monospaced)).foregroundStyle(.mutedInk).textSelection(.enabled)
        }
        Text(cliHelp)
            .foregroundStyle(.mutedInk).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        field("Model ID") { TextField("Use the CLI default", text: $profile.model) }
    }

    private var cliHelp: String {
        switch profile.provider {
        case .geminiCLI:
            return "Configure gemini in Terminal first. For personal Google AI plans, choose Antigravity CLI instead."
        case .antigravity:
            return "Sign in with agy login in Terminal. Use agy models to check which models your plan includes."
        default:
            let login = profile.provider == .codex ? "codex login" : "claude auth login"
            return "Sign in with \(login) in Terminal. Runs use your installed tool’s account and limits. Daymark does not read login tokens."
        }
    }

    private var geminiModels: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Gemini 4").fontWeight(.medium)
                ForEach(profile.provider.suggestedModels, id: \.self) { id in
                    let label = String(id.dropFirst("gemini-4-".count)).capitalized
                    let selected = profile.model == id
                    Button { profile.model = id } label: {
                        HStack(spacing: 4) {
                            if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)) }
                            Text(label)
                        }.font(.system(size: 12, weight: .medium)).foregroundStyle(selected ? Color.brand : .ink)
                            .frame(width: 75, height: 26)
                            .background(selected ? Color.brand.opacity(0.12) : .wash, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).help(id).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if profile.model == "gemini-4-argon" && profile.provider == .gemini {
                Text("Google is retiring Argon. API requests will route to Carbon at Carbon rates from 15 December 2026.")
                    .font(.system(size: 12)).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Availability depends on your plan and client. You can edit the model ID above.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var httpFields: some View {
        if !profile.provider.requiresKey {
            field("API base URL") {
                TextField("https://example.com/v1", text: $profile.endpoint)
                    .disabled(profile.hasKey)
            }
            if profile.hasKey {
                Text("Create a new connection to use another address with a saved key.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
        }
        field(profile.provider.requiresKey ? "API key" : "Optional API key") {
            HStack {
                SecureField(profile.hasKey ? "Type to replace saved key" : "Stored in Keychain", text: $key)
                    .disabled(clearKey)
                if profile.hasKey && !profile.provider.requiresKey {
                    Toggle("Remove", isOn: $clearKey)
                }
            }
        }
        field("Model ID") {
            HStack {
                TextField("Exact model ID", text: $profile.model)
                if discovering != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { stopDiscovery() }
                } else if models.isEmpty {
                    Button("Find models") { discover() }
                } else {
                    Menu("\(models.count) found") {
                        ForEach(models, id: \.self) { id in Button(id) { profile.model = id } }
                    }.fixedSize()
                    IconButton("Refresh models", "arrow.clockwise") { discover() }
                }
            }
        }
        Text(profile.provider.isLocal
             ? "Start the local server first. Check its model settings for any cloud routing."
             : "Find models contacts the provider with your key. Choose a text model that supports chat.")
            .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            content().accessibilityLabel(label)
        }
    }

    private func changeProvider(_ value: AgentProvider) {
        guard !existing, profile.provider != value else { return }
        stopDiscovery()
        profile = AgentProfile(provider: value)
        clearKey = false
        key = ""
        inputRate = ""
        outputRate = ""
        cachedRate = ""
        error = nil
    }

    private func stopDiscovery() {
        discovering?.cancel()
        discovering = nil
        discoveryID = UUID()
        models = []
    }

    private func discover() {
        stopDiscovery()
        error = nil
        let service = AgentService(database: model.db)
        let id = discoveryID
        discovering = Task { @MainActor in
            defer { if discoveryID == id { discovering = nil } }
            do {
                let found = try await service.models(for: profile, apiKey: apiKey)
                guard discoveryID == id else { return }
                models = found
                if models.count == 1, profile.model.isEmpty { profile.model = found[0] }
            } catch {
                if discoveryID == id { self.error = error.localizedDescription }
            }
        }
    }

    private func save() {
        do {
            var value = profile
            value.inputPrice = try parse(inputRate)
            value.outputPrice = try parse(outputRate)
            value.cachedPrice = try parse(cachedRate)
            let key = apiKey
            let service = AgentService(database: model.db)
            saving = true
            Task { @MainActor in
                defer { saving = false }
                do {
                    let result = try await Task.detached { [value] in try service.saveProfile(value, apiKey: key) }.value
                    model.reload()
                    saved(result)
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove() {
        let service = AgentService(database: model.db)
        let id = profile.id
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                try await Task.detached { try service.deleteProfile(id) }.value
                model.reload()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func parse(_ raw: String) throws -> Double? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        guard let rate = Double(value) else { throw DaymarkError("Enter prices as numbers, such as 2.50.") }
        return rate
    }
}
