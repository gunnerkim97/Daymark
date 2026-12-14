import SwiftUI
import DaymarkCore

struct AgentMemoryDetail: View {
    @EnvironmentObject private var model: Workspace
    let run: AgentRun
    @State private var showEvidence = false
    @State private var propose = false

    var body: some View {
        if let actions = AgentService(database: model.db).memoryActions(for: run) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    heading
                    Spacer(minLength: 0)
                    buttons(actions)
                }
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    buttons(actions)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.panel(padding: 14)
                .sheet(isPresented: $showEvidence) { AgentReceiptSheet(run: run) }
                .sheet(isPresented: $propose) { AgentHandoffSheet(id: run.id) }
        }
    }

    private var heading: some View {
        Label("Session memory", systemImage: "point.3.connected.trianglepath.dotted")
            .font(.headline).foregroundStyle(.iris).fixedSize()
    }

    private func buttons(_ actions: AgentMemoryActions) -> some View {
        HStack(spacing: 9) {
            if actions.inspect {
                Button("View briefing", systemImage: "doc.text.magnifyingglass") { showEvidence = true }
                    .help("Review the available evidence and compare the estimate with reported input tokens")
            }
            if actions.propose {
                Button("Propose outcome", systemImage: "square.and.pencil") { propose = true }
                    .help("Draft an editable proposal for review in Memory")
            }
        }.fixedSize()
    }
}

struct AgentReceiptSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let run: AgentRun
    @State private var evidence: MemoryBriefing?
    @State private var checkedRevision: Int?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Session briefing").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                InfoTag(run.agent, symbol: "person", color: .iris)
                Text(run.destination ?? run.provider.label).foregroundStyle(.mutedInk).lineLimit(1)
                Spacer(minLength: 0)
                if !run.model.isEmpty {
                    Text(run.model).font(.callout).lineLimit(1).truncationMode(.middle).help(run.model)
                }
            }
            if run.status != .completed {
                Text("The briefing was prepared. Delivery could not be confirmed.")
                    .font(.callout).foregroundStyle(.amber)
            }
            if let evidence, checkedRevision == model.revision {
                if evidence.changed, model.enabled(.memory) {
                    HStack {
                        Label("Evidence changed", systemImage: "clock.arrow.circlepath")
                            .font(.callout).foregroundStyle(.mutedInk)
                        Spacer()
                        Button("Review changes") {
                            dismiss()
                            model.go(.memory, section: .memoryReceipt(evidence.receipt.id))
                        }.help("Check which lines can still be used and open their current sources")
                    }
                }
                AgentMemoryEvidenceView(briefing: evidence, message: nil, usage: run.usage)
            } else if let error {
                EmptyPanel("Briefing unavailable", symbol: "doc.text.magnifyingglass", message: error)
            } else {
                ProgressView("Checking evidence…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(22).frame(width: 542, height: 546)
            .task(id: model.revision) {
                let service = AgentService(database: model.db)
                do {
                    let result = try await Task.detached(priority: .userInitiated) { [id = run.id] in
                        try service.sentBriefing(for: id)
                    }.value
                    try Task.checkCancellation()
                    evidence = result
                    checkedRevision = model.revision
                    self.error = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    evidence = nil
                    self.error = error.localizedDescription
                }
            }
    }
}

private struct AgentHandoffSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var review: AgentHandoffReview?
    @State private var error: String?

    var body: some View {
        Group {
            if let review {
                AgentHandoffEditor(review: review)
            } else if let error {
                VStack {
                    EmptyPanel("Outcome unavailable", symbol: "lock", message: error)
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }.padding(22).frame(width: 425, height: 235)
            } else {
                ProgressView("Checking access…").frame(width: 425, height: 235)
            }
        }.task {
            let service = AgentService(database: model.db)
            do {
                let result = try await Task.detached(priority: .userInitiated) { [id] in
                    try service.handoffReview(id)
                }.value
                try Task.checkCancellation()
                guard let result else {
                    throw DaymarkError("Enable Memory entries and allow the linked project and task before adding a session outcome.")
                }
                review = result
            } catch { self.error = error.localizedDescription }
        }
    }
}
