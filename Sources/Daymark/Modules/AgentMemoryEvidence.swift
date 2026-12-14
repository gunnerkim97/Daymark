import SwiftUI
import DaymarkCore

extension MemoryClass {
    var sessionLabel: String {
        switch self {
        case .semantic: "Fact"
        case .episodic: "Event"
        case .procedural: "Method"
        case .preference: "Preference"
        case .decision: "Decision"
        case .negative: "Failed attempt"
        case .prospective: "Next step"
        }
    }

    var sessionColor: Color {
        switch self {
        case .negative: .coral
        case .decision, .preference: .iris
        case .semantic, .episodic: .tide
        case .procedural, .prospective: .brand
        }
    }
}

struct AgentMemoryEvidenceView: View {
    let briefing: MemoryBriefing
    let message: String?
    let usage: AgentUsage?
    var original: MemoryBriefing?
    var excluded: Binding<Set<String>>?
    @State private var exact = false

    private var available: MemoryBriefing { original ?? briefing }

    private func included(_ id: String) -> Binding<Bool>? {
        guard let excluded else { return nil }
        return Binding(get: { !excluded.wrappedValue.contains(id) }, set: { value in
            if value { excluded.wrappedValue.remove(id) }
            else { excluded.wrappedValue.insert(id) }
        })
    }

    private var receipt: MemoryReceipt { briefing.receipt }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Estimated briefing tokens").foregroundStyle(.mutedInk)
                    Spacer()
                    Text("\(receipt.estimatedTokens.formatted()) of \(receipt.budget.formatted())")
                        .fontWeight(.semibold).monospacedDigit()
                }
                ProgressView(value: Double(receipt.estimatedTokens), total: Double(receipt.budget))
                    .tint(.iris).accessibilityLabel("Estimated briefing tokens")
                    .accessibilityValue("\(receipt.estimatedTokens) of \(receipt.budget)")
                if let usage {
                    HStack {
                        Text("Reported input for the whole request").foregroundStyle(.mutedInk)
                        Spacer()
                        Text(usage.inputTokens.map { $0.formatted() + " tokens" } ?? "Unavailable")
                            .fontWeight(.medium).monospacedDigit()
                    }
                }
            }.font(.system(size: 12.5))
            Picker("Review", selection: $exact) {
                Text("Evidence (\(receipt.selections.count))").tag(false)
                Text(message == nil ? (briefing.changed ? "Available excerpts" : "Briefing text") : "Exact message").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            if briefing.changed {
                let missing = receipt.selections.count - briefing.facts.count
                Label("\(missing) of \(receipt.selections.count) original excerpts are unavailable or changed.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if exact {
                ScrollView {
                    Text(verbatim: message ?? briefing.context).textSelection(.enabled)
                        .font(.system(size: 12.5, design: .monospaced)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                }
            } else if available.facts.isEmpty {
                EmptyPanel(briefing.changed ? "Sources unavailable" : "No matching evidence", symbol: "doc.text.magnifyingglass",
                           message: briefing.changed ? "The original text is never reconstructed from a newer source."
                                : "No memory excerpts are included in this request.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(available.receipt.selections) { choice in
                            if let fact = available.facts.first(where: { $0.id == choice.id }),
                               let source = fact.evidence.first {
                                AgentEvidenceCard(fact: fact, choice: choice, source: source, included: included(choice.id))
                            }
                        }
                    }.padding(.bottom, 2)
                }
            }
        }
    }
}

private struct AgentEvidenceCard: View {
    let fact: MemoryFact
    let choice: MemorySelection
    let source: MemoryEvidence
    let included: Binding<Bool>?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                InfoTag(fact.category.sessionLabel, color: fact.category.sessionColor, dense: true)
                InfoTag(fact.trust.label, color: fact.trust.established ? .good : .amber, dense: true)
                if choice.conflicting {
                    InfoTag("Conflict", symbol: "exclamationmark.triangle", color: .coral, dense: true)
                }
                Spacer(minLength: 0)
                if let included {
                    Toggle("Include", isOn: included).toggleStyle(.checkbox).controlSize(.small)
                        .accessibilityLabel("Include \(fact.statement)").help("Include this excerpt in the request")
                }
            }
            Text(verbatim: fact.statement).font(.system(size: 13, weight: .semibold))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            let quote = String(source.quote.prefix(choice.excerptLimit))
            if !quote.isEmpty, quote != fact.object.name {
                Text(verbatim: quote).font(.callout).foregroundStyle(.mutedInk)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 10).overlay(alignment: .leading) {
                        Rectangle().fill(.iris.opacity(0.35)).frame(width: 2)
                    }
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(verbatim: source.location).foregroundStyle(.mutedInk).textSelection(.enabled)
                        Spacer(minLength: 0)
                        Text(source.recordedAt.formatted(date: .abbreviated, time: .omitted))
                            .monospacedDigit().foregroundStyle(.mutedInk)
                    }
                    TagFlow {
                        ForEach(choice.reasons, id: \.self) { reason in
                            InfoTag(reason, color: .mutedInk, dense: true)
                        }
                    }
                    Text(verbatim: fact.id).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                        .accessibilityLabel("Citation \(fact.id)")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            } label: {
                HStack(spacing: 12) {
                    Text("Source and match").foregroundStyle(.brand)
                    Spacer(minLength: 0)
                    Text(verbatim: source.title).lineLimit(1).monospacedDigit().foregroundStyle(.mutedInk)
                        .help(source.title)
                }
            }.font(.system(size: 12))
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }
}

struct AgentSessionPreview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let draft: AgentRequest
    let options: AgentMemoryOptions
    let send: (AgentRequestReview) -> Void
    @State private var reviewed: AgentRequestReview?
    @State private var error: String?
    @State private var checking = false
    @State private var excluded = Set<String>()
    private var selection: AgentRequestReview? { try? reviewed?.excludingMemory(excluded) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Review request").font(.title2.bold())
                Spacer()
                if let title = options.projectName {
                    InfoTag(title, symbol: "folder", color: .tide).frame(maxWidth: 250, alignment: .trailing)
                }
            }
            AgentDestination(profile: options.profile)
            if let selection, let memory = selection.memory {
                AgentMemoryEvidenceView(briefing: memory, message: selection.message, usage: nil,
                                        original: reviewed?.memory, excluded: $excluded)
            } else if let error {
                EmptyPanel("Preview unavailable", symbol: "exclamationmark.triangle", message: error)
            } else {
                ProgressView("Finding project evidence…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 12) {
                Text("Only checked evidence is added to your request. Charges may apply.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Send request", systemImage: "arrow.up.circle") {
                    if let selection { send(selection) }
                }.buttonStyle(.borderedProminent).disabled(selection == nil || checking)
                    .keyboardShortcut(.return, modifiers: .command).help("Send the reviewed message (⌘↩)")
            }
        }.padding(22).frame(width: 542, height: 546)
            .task(id: model.revision) { await refresh() }
    }

    private func refresh() async {
        guard error == nil else { return }
        checking = true
        let service = AgentService(database: model.db)
        do {
            guard try service.memoryOptions(profileID: options.profile.id, taskID: draft.taskID) == options else {
                throw DaymarkError("Sharing settings changed. Review the connection again.")
            }
            let result = try await service.sessionReview(draft)
            try Task.checkCancellation()
            if let reviewed {
                guard reviewed.memoryDigest == result.memoryDigest, reviewed.message.utf8.elementsEqual(result.message.utf8) else {
                    throw DaymarkError("The selected evidence changed. Open a new preview.")
                }
            } else {
                reviewed = result
            }
            checking = false
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            reviewed = nil
            checking = false
            self.error = error.localizedDescription
        }
    }
}
