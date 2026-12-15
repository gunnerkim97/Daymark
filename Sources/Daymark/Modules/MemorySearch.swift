import SwiftUI
import DaymarkCore

struct MemorySearch: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @FocusState private var focused: Bool
    @State private var nextFact: MemoryFact?
    @State private var asking: MemoryAnswerSession?
    @State private var refiningSearch = false
    @State private var result: MemoryBriefing?
    @State private var budget: MemoryBudget = .normal
    @State private var lookup: Task<Void, Never>?
    @State private var failed: String?
    @State private var generation = UUID()
    @State private var reviewing = false
    private var policy: MemoryPolicy? { model.memoryPolicy }
    private var needsConsent: Bool {
        guard let policy else { return false }
        return policy.embedding.usesNetwork && !policy.indexOnLoopback
    }
    private var trimmed: String { desk.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                    TextField("Try a name, decision or question", text: $desk.query)
                        .textFieldStyle(.plain).font(.system(size: 15))
                        .focused($focused).onSubmit { start() }
                    if lookup != nil {
                        ProgressView().controlSize(.small)
                        Button("Stop") { reset() }
                    } else {
                        Button("Search") { start() }.buttonStyle(.borderedProminent)
                            .disabled(trimmed.isEmpty)
                    }
                }
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        MemoryCategoryPicker(category: $desk.category)
                        Spacer(minLength: 10)
                        MemoryBudgetMenu(selection: $budget)
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 9) {
                        MemoryCategoryPicker(category: $desk.category)
                        MemoryBudgetMenu(selection: $budget)
                    }
                }
                if let policy, needsConsent {
                    Text("Search stays on this Mac unless you choose the server for this query.")
                        .font(.callout).foregroundStyle(.mutedInk)
                    if reviewing {
                        MemoryTransmission(settings: policy.embedding, texts: [trimmed], use: .query)
                        HStack {
                            Button("Keep local") { run(approve: false) }
                            Spacer()
                            Button("Send this query") { run(approve: true) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                } else if let policy, policy.indexOnLoopback {
                    Label("Using \(policy.embedding.displayName) on \(policy.embedding.service.endpoint)", systemImage: "desktopcomputer")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
            }.panel()
            if let failed { MemoryNotice(failed) }
            if let result {
                if model.enabled(.agents), !result.facts.isEmpty {
                    let choices = MemoryAnswer.sources(in: result)
                    if !choices.isEmpty {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Ask about these results").font(.headline)
                                Text("Choose passages for a draft, then approve a separate evidence check. Each request may cost money.")
                                    .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Button("Ask Memory", systemImage: "text.bubble") {
                                asking = MemoryAnswerSession(question: trimmed, sources: choices, project: desk.project)
                            }.fixedSize()
                        }.panel(padding: 14)
                    }
                }
                HStack(spacing: 8) {
                    Button("Follow this question", systemImage: "text.magnifyingglass") {
                        desk.followDraft = .init(question: trimmed, category: desk.category, budget: budget)
                        desk.open(.following)
                    }
                    Spacer()
                    Button("Following") { desk.open(.following) }.buttonStyle(.link)
                }
                MemoryBriefingView(result: result) { fact in desk.inspect(fact) }
            } else if failed == nil && !reviewing && lookup == nil {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Trace a decision").font(.headline)
                    Text("Start with a topic or project. Each result links to the words behind it, the date and the reasons it appeared in your search.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Button("Browse the timeline", systemImage: "clock") { desk.open(.timeline) }
                }.frame(maxWidth: .infinity, alignment: .leading).panel()
            }
        }
        .sheet(item: $asking, onDismiss: {
            if refiningSearch {
                refiningSearch = false
                focused = true
            } else if let nextFact {
                self.nextFact = nil
                desk.inspect(nextFact)
            }
        }) { session in
            MemoryAnswerSheet(session: session, refine: {
                // Leave the original query editable. Never submit the model
                // question or trigger a server search by dismissing a sheet.
                refiningSearch = true
                asking = nil
            }) { fact in
                nextFact = fact
                asking = nil
            }.environmentObject(model)
        }
        .onAppear { budget = policy?.budget ?? .normal; focused = true }
        .onDisappear { reset() }
        .onChange(of: model.revision) { reset() }
        .onChange(of: desk.query) { reset() }
        .onChange(of: desk.project) { reset() }
        .onChange(of: desk.category) { reset() }
        .onChange(of: budget) { reset() }
    }

    private func reset() {
        generation = UUID()
        lookup?.cancel()
        lookup = nil
        result = nil
        failed = nil
        reviewing = false
    }
    private func start() {
        guard !trimmed.isEmpty, lookup == nil else { return }
        reset()
        if needsConsent { reviewing = true } else { run(approve: false) }
    }
    private func run(approve: Bool) {
        guard let revision = policy?.revision, !trimmed.isEmpty else { return }
        reset()
        let ticket = generation
        let query = MemoryRequest(trimmed, project: desk.project, budget: budget, limit: 32, category: desk.category)
        lookup = Task {
            defer { if ticket == generation { lookup = nil } }
            do {
                let value = try await model.memoryJob {
                    try await $0.retrieve(query, approveServerQuery: approve, expectedPolicy: revision)
                }
                guard generation == ticket, revision == policy?.revision else { return }
                result = value
                model.refreshMemory(scheduled: true)
            } catch {
                if generation == ticket && !Task.isCancelled { failed = error.localizedDescription }
            }
        }
    }
}

struct MemoryBudgetMenu: View {
    @Binding var selection: MemoryBudget
    var body: some View {
        Picker("Token budget", selection: $selection) {
            ForEach(MemoryBudget.allCases, id: \.self) { value in
                Text(value.rawValue.formatted()).tag(value)
            }
        }.pickerStyle(.segmented).fixedSize().monospacedDigit()
    }
}

struct MemoryCategoryPicker: View {
    @Binding var category: MemoryClass?
    var body: some View {
        Picker("Kind", selection: $category) {
            Text("All kinds").tag(nil as MemoryClass?)
            ForEach(MemoryClass.allCases, id: \.self) { item in
                Label(item.title, systemImage: item.symbol).tag(Optional(item))
            }
        }.labelsHidden().fixedSize()
    }
}

struct MemoryTransmission: View {
    let settings: MemoryEmbeddingSettings
    let texts: [String]
    let use: MemoryEmbeddingUse
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MemoryMeasurement("Destination", settings.service.endpoint)
            MemoryMeasurement("Model", settings.service.model)
            if settings.service.credentialProfileID != nil {
                Label("Uses the selected profile’s saved credential", systemImage: "key")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            Text("Text to send").font(.headline)
            ForEach(texts.indices, id: \.self) { index in
                Text(verbatim: settings.service.template.prepare(texts[index], for: use))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(.memoryInk.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }
}
