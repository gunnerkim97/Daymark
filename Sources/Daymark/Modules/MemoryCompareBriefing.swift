import DaymarkCore
import SwiftUI

/// A preview only. Re-run ranking in the receipt's scope, without a client
/// cache, a loopback request, an approval prompt or a new receipt.
struct MemoryCompareBriefing: View {
    @EnvironmentObject private var model: Workspace
    let receipt: MemoryReceipt
    let inspect: (MemoryFact) -> Void

    @State private var text = ""
    @State private var budget: MemoryBudget
    @State private var result: MemoryContinuation?
    @State private var job: UUID?
    @State private var message: String?
    @State private var includeUnchanged = false
    @FocusState private var focused: Bool

    init(receipt: MemoryReceipt, inspect: @escaping (MemoryFact) -> Void) {
        self.receipt = receipt
        self.inspect = inspect
        _budget = State(initialValue: MemoryBudget(rawValue: receipt.budget) ?? .normal)
    }

    private var valid: Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && value.utf8.count <= 4_096
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("What matters now?").font(.headline)
                Spacer()
                InfoTag(receipt.project == nil ? "Workspace" : "Same project", symbol: "scope", color: .memoryInk)
            }
            TextField("Enter a question or topic", text: $text)
                .textFieldStyle(.roundedBorder).focused($focused)
                .accessibilityLabel("Question for this comparison")
                .onSubmit { start() }
            HStack(spacing: 10) {
                MemoryBudgetMenu(selection: $budget)
                Spacer(minLength: 0)
                if job != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { reset() }
                } else {
                    Button("Compare", systemImage: "arrow.triangle.2.circlepath") { start() }
                        .disabled(!valid)
                }
            }
            if text.utf8.count > 4096 {
                MemoryNotice("Shorten the question to 4,096 UTF-8 bytes.")
            }
            if let message { MemoryNotice(message) }
            if let result {
                findings(result)
            } else if job == nil {
                Label("On this Mac", systemImage: "lock").foregroundStyle(.tide).font(.headline)
                Text("Find current evidence and see what an agent could reuse from this briefing. The original query wasn’t saved. This preview stays on your Mac and creates no receipt.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { focused = true }
        .onChange(of: text) { reset() }
        .onChange(of: budget) { reset() }
        .task(id: job) {
            guard let job else { return }
            let id = receipt.id
            let query = request()
            do {
                let preview = try await model.memoryJob { try await $0.resume(id, with: query) }
                guard !Task.isCancelled, job == self.job, query == request() else { return }
                result = preview
                self.job = nil
            } catch {
                guard !Task.isCancelled, job == self.job else { return }
                message = error.localizedDescription
                self.job = nil
            }
        }
    }

    private func request() -> MemoryRequest {
        var query = MemoryRequest(text.trimmingCharacters(in: .whitespacesAndNewlines),
                                  project: receipt.project, budget: budget, limit: 32, session: receipt.session)
        query.numberedCitations = receipt.numberedCitations == true
        query.contextByteLimit = receipt.contextByteLimit
        query.allowLocalServer = false
        query.recordReceipt = false
        return query
    }

    private func start() {
        guard valid, job == nil else { return }
        reset()
        job = UUID()
    }

    private func reset() {
        job = nil
        result = nil
        message = nil
        includeUnchanged = false
    }

    private func findings(_ value: MemoryContinuation) -> some View {
        let current = value.briefing
        let rows = Array(current.facts.enumerated()).filter { includeUnchanged || value.order[$0.offset] == 0 }
        return VStack(alignment: .leading, spacing: 11) {
            TagFlow {
                InfoTag("\(value.added) new or changed", color: .tide)
                InfoTag("\(value.metrics.reused) reusable", color: .memoryInk)
                InfoTag("\(value.metrics.dropped) left out", color: .mutedInk)
            }
            MemoryMeasurement("New text", "\(value.metrics.incrementalTokens.formatted()) est. tokens")
            MemoryMeasurement("Full briefing", "\(current.receipt.estimatedTokens.formatted()) est. tokens")
            if let fallback = current.receipt.fallback {
                Text(verbatim: fallback).font(.callout).foregroundStyle(.mutedInk)
            }
            if value.metrics.reused > 0 {
                Toggle("Show reusable claims", isOn: $includeUnchanged).toggleStyle(.checkbox)
            }
            if rows.isEmpty {
                Text(current.facts.isEmpty ? "No current evidence matches this question." :
                        "Every selected passage is unchanged.")
                    .foregroundStyle(.mutedInk)
            }
            ForEach(rows, id: \.element.id) { offset, fact in
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(value.order[offset] == 0 ? "New to this briefing" : "Previously #\(value.order[offset])")
                            .font(.callout.weight(.semibold)).foregroundStyle(.tide)
                        Spacer()
                        if current.receipt.selections[offset].conflicting {
                            InfoTag("Conflict", color: .coral, dense: true)
                        }
                    }
                    MemoryClaimRow(fact: fact) { inspect(fact) }
                }.panel(padding: 13)
            }
            Text("A line can leave the briefing because the question or budget changed, or because the source became unavailable. Estimates cover evidence text only.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }
}
