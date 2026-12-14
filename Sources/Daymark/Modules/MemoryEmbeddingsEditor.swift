import SwiftUI
import DaymarkCore

/// Edits a draft. Its owner reviews and commits workspace changes separately.
/// No network discovery, test request, or model download on appearance.
struct MemoryEmbeddingsEditor: View {
    @Binding var settings: MemoryEmbeddingSettings
    var profiles: [AgentProfile] = []

    @State private var appleStatus: MemoryAppleModelStatus?
    @State private var inspecting = false
    @State private var reviewed: MemoryEmbeddingSettings?
    @State private var testing: Task<Void, Never>?
    @State private var succeeded = false
    @State private var failure: String?

    private var connections: [AgentProfile] {
        profiles.filter { $0.hasKey && $0.provider.supportsEmbeddings }
    }
    private var problem: String? {
        do { try settings.validate(profiles: profiles); return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Embedding model").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 6)
                Picker("Embedding model", selection: $settings.provider) {
                    ForEach(MemoryEmbeddingProvider.allCases, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }.labelsHidden().frame(maxWidth: 186, alignment: .trailing)
            }
            switch settings.provider {
            case .appleEnglish, .appleKorean: apple
            case .localQwen: MemoryLocalQwen()
            case .server: server
            case .off: hint("Use text search without generating new vectors.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
        .task(id: settings.provider) {
            let snapshot = settings
            appleStatus = nil
            inspecting = true
            let result = await snapshot.appleModelStatus()
            guard !Task.isCancelled else { return }
            appleStatus = result
            inspecting = false
        }
        .onChange(of: settings) {
            resetTest()
            if !settings.usesNetwork, (try? settings.validate()) == nil {
                // Discard unfinished URLs and other invalid hidden fields.
                settings.service = .multilingualE5
            }
        }
        .onDisappear { resetTest() }
    }

    @ViewBuilder private var apple: some View {
        TagFlow {
            InfoTag("On this Mac", symbol: "desktopcomputer")
            if inspecting {
                InfoTag("Checking installation", symbol: "clock", color: .mutedInk)
            } else if appleStatus?.installed == true {
                InfoTag("Installed", symbol: "checkmark.circle")
            } else {
                InfoTag("Unavailable", symbol: "exclamationmark.triangle", color: .amber)
            }
        }
        if !inspecting && appleStatus?.installed != true {
            hint("This Apple model is missing. Daymark can still search by text. Choose another model to add semantic results.")
        } else {
            hint(settings.provider == .appleEnglish
                 ? "For Latin-script text. Choose Qwen3 or a multilingual server to search Korean passages in English."
                 : "For text containing Hangul. Choose Qwen3 or a multilingual server to search English passages in Korean.")
        }
        if let status = appleStatus {
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                number("Model revision", status.revision)
                number("Vector dimensions", status.dimension)
                number("Tokens per input", status.tokenLimit)
            }
        }
    }

    private func number(_ label: String, _ value: Int) -> some View {
        GridRow {
            Text(label).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading)
            Text(value, format: .number).monospacedDigit().gridColumnAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }

    private var server: some View {
        Group {
            HStack {
                if settings.isLoopback {
                    InfoTag("Local server", symbol: "desktopcomputer")
                } else {
                    InfoTag("External server", symbol: "network", color: .amber)
                }
                Spacer()
                Menu("Presets") {
                    Button("Multilingual E5 example") { settings.service = .multilingualE5 }
                    Button("Qwen3 via llama.cpp") { settings.service = .qwen3 }
                    Divider()
                    ForEach([AgentProvider.llamaCpp, .omlx, .lmStudio, .ollama], id: \.self) { provider in
                        Button("Use \(provider.label) address") {
                            selectCredential(nil)
                            settings.service.endpoint = provider.defaultEndpoint
                        }
                    }
                }.fixedSize().help("Choose a local model preset or fill in the API address")
            }
            hint(settings.isLoopback
                 ? "Indexing sends selected passages to this server. Search sends your query. Use a local service you trust."
                 : "Selected passages and search queries leave this Mac. The provider may retain text or charge for requests.")
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                credentialRow
                field("API base URL") {
                    TextField("http://127.0.0.1:8765/v1", text: $settings.service.endpoint)
                        .disabled(settings.service.credentialProfileID != nil)
                        .help("Use a base URL without credentials. Daymark appends /embeddings.")
                }
                field("Model ID") { TextField("Exact server name", text: $settings.service.model) }
                field("Revision") { TextField("Version or build ID", text: $settings.service.revision) }
                field("Dimensions") {
                    TextField("1–4096", text: width)
                        .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 88)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                field("Input format") {
                    Picker("Input format", selection: $settings.service.template) {
                        Text("Plain text").tag(MemoryEmbeddingTemplate.plain)
                        Text("E5 prefixes").tag(MemoryEmbeddingTemplate.e5)
                        Text("Qwen3 instruction").tag(MemoryEmbeddingTemplate.qwen3)
                    }.labelsHidden().help("E5 prefixes both kinds of input. Qwen3 adds an instruction to queries only.")
                }
                field("Pooling") {
                    Picker("Pooling", selection: $settings.service.pooling) {
                        Text("Model default").tag(MemoryEmbeddingPooling.model)
                        Text("Mean").tag(MemoryEmbeddingPooling.mean)
                        Text("CLS token").tag(MemoryEmbeddingPooling.cls)
                        Text("Last token").tag(MemoryEmbeddingPooling.last)
                    }.labelsHidden().help("Match how your server combines token vectors.")
                }
            }
            hint("Match the server’s model, dimensions and pooling. Change the revision whenever the weights or tokenizer change.")
            if let problem { issue(problem) }
            Divider()
            testControls
        }
    }

    private var credentialRow: some View {
        field("API key") {
            Picker("API key", selection: Binding(get: { settings.service.credentialProfileID }, set: selectCredential)) {
                Text("None").tag(nil as UUID?)
                if let id = settings.service.credentialProfileID, !connections.contains(where: { $0.id == id }) {
                    Text("Unavailable connection").tag(Optional(id))
                }
                ForEach(connections) { profile in
                    Text(profile.name).lineLimit(1).tag(Optional(profile.id))
                }
            }.labelsHidden()
                .help("Choose a saved Agents connection to use its address and Keychain item.")
        }
    }

    private var width: Binding<String> {
        Binding(get: { settings.service.dimension > 0 ? String(settings.service.dimension) : "" }, set: { value in
            settings.service.dimension = Int(value) ?? 0
        })
    }

    private func selectCredential(_ id: UUID?) {
        do {
            let connection = id.flatMap { selected in connections.first { $0.id == selected } }
            try settings.service.useCredential(from: connection)
        } catch { failure = error.localizedDescription }
    }

    private func field<Control: View>(_ name: String, @ViewBuilder control: () -> Control) -> some View {
        GridRow {
            Text(name).foregroundStyle(.mutedInk).fixedSize()
            control().accessibilityLabel(name).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.mutedInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func issue(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var testControls: some View {
        HStack {
            if testing != nil {
                ProgressView().controlSize(.small)
                Button("Cancel test") { resetTest() }
            } else {
                Button("Test connection…") { reviewed = settings }.disabled(problem != nil)
                if succeeded { InfoTag("Vectors verified", symbol: "checkmark.circle") }
            }
        }
        .confirmationDialog("Send two sample queries?",
                            isPresented: Binding(get: { reviewed != nil }, set: { if !$0 { reviewed = nil } }),
                            presenting: reviewed) { snapshot in
            Button("Send samples") { startTest(snapshot) }
            Button("Cancel", role: .cancel) {}
        } message: { snapshot in
            Text("Daymark will send “Lunch plans” and “점심 계획” to \(snapshot.service.endpoint) using \(snapshot.service.model). No workspace content is included. Charges may apply.")
        }
        if let failure { issue(failure) }
    }

    private func startTest(_ snapshot: MemoryEmbeddingSettings) {
        guard settings == snapshot, problem == nil else { return }
        resetTest()
        testing = Task { @MainActor in
            do {
                _ = try await MemoryEmbedder(settings: snapshot).embed(["Lunch plans", "점심 계획"], use: .query)
                guard !Task.isCancelled else { return }
                succeeded = true
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            testing = nil
        }
    }

    private func resetTest() {
        testing?.cancel()
        testing = nil
        reviewed = nil
        succeeded = false
        failure = nil
    }
}
