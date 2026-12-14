import SwiftUI
import DaymarkCore

struct WorkerSummaryEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let worker: WorkerStatus
    @State private var profile: UUID?
    @State private var goal = TeamSummary.outcome
    @State private var request = false
    @State private var answer = false
    @State private var checked: WorkerSummary.Preview?
    @State private var error: String?
    @State private var adding: AgentProfile?
    @State private var submitted = false

    init(worker: WorkerStatus) { self.worker = worker }
    private var options: WorkerSummary.Options? {
        profile.map { WorkerSummary.Options(source: worker.id, profile: $0, goal: goal,
                                            includeRequest: request, includeResult: answer) }
    }

    var body: some View {
        let run = worker.source
        let profiles = model.items(AgentProfile.self)
        VStack(alignment: .leading, spacing: 14) {
            Text("Summarize one worker").font(.title2.bold())
            HStack(spacing: 8) {
                AgentActivityLabel(status: run.status)
                Text(run.teamMemberName ?? run.agent).fontWeight(.semibold).lineLimit(1)
                Spacer()
                InfoTag(run.provider.label, color: .tide)
            }
            Text(run.title).lineLimit(2).help(run.title)
            if let checked {
                review(checked)
            } else {
                optionsPanel(profiles)
            }
            if let error {
                Text(error).foregroundStyle(.coral).font(.callout).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 9) {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let checked {
                    Button("Back") { self.checked = nil; error = nil }
                    Button("Run summary") { submit(checked) }.buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command).disabled(submitted || !model.enabled(.agents))
                } else {
                    Button("Review request") { preview() }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(options == nil || !model.enabled(.agents))
                }
            }
        }.frame(width: 514).padding(22)
        .onAppear {
            if let id = worker.source.teamMemberID, let member = model.item(TeamMember.self, id: id) {
                goal = member.summary
            }
        }
        .sheet(item: $adding) { candidate in
            AgentConnectionEditor(profile: candidate) { saved in profile = saved.id }
        }
    }

    private func optionsPanel(_ profiles: [AgentProfile]) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            if profiles.isEmpty {
                AgentProviderMenu { adding = AgentProfile(provider: $0) }
            } else {
                Picker("Summarize with", selection: $profile) {
                    Text("Choose a connection").tag(nil as UUID?)
                    ForEach(profiles) { destination in
                        Text(destination.name).tag(Optional(destination.id))
                    }
                }
            }
            Picker("Emphasis", selection: $goal) {
                ForEach(TeamSummary.allCases, id: \.self) { choice in Text(choice.label).tag(choice) }
            }.labelsHidden().pickerStyle(.segmented)
            Divider()
            Text("Includes the latest eight activity updates, or fewer when available.")
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Include original request (up to 1,500 characters)", isOn: $request)
                .disabled(worker.source.prompt.isEmpty)
            Toggle("Include answer (up to 3,000 characters)", isOn: $answer)
                .disabled(worker.source.output.isEmpty)
            Text("No notes, linked tasks or other workers are attached. Reported updates can contain private text. Review before sending.")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }

    private func review(_ checked: WorkerSummary.Preview) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            if let destination = checked.review.profile {
                HStack(spacing: 8) {
                    InfoTag(destination.name, symbol: "arrow.up.right", color: .iris)
                    Text(destination.destination).font(.callout).lineLimit(1).help(destination.destination)
                    Spacer()
                    Text(destination.model.isEmpty ? "Default model" : destination.model)
                        .font(.callout).foregroundStyle(.mutedInk).lineLimit(1).help(destination.model)
                }
            }
            ScrollView {
                Text(checked.review.message).font(.system(size: 12)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 180).panel(padding: 12)
            Label("One model call. Usage is recorded as a separate run. Charges may apply.", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func preview() {
        guard let options else { return }
        do {
            error = nil
            checked = try WorkerSummary.preview(options, in: model.db)
        } catch { self.error = error.localizedDescription }
    }

    private func submit(_ preview: WorkerSummary.Preview) {
        guard !submitted, model.enabled(.agents) else { return }
        do {
            submitted = true
            let receipt = try WorkerSummary.prepare(preview.options, digest: preview.digest, in: model.db)
            model.reload()
            dismiss()
            Task { @MainActor in
                let service = AgentService(database: model.db)
                do {
                    let updated = try await service.execute(receipt.agentRunID)
                    model.reload()
                    if updated.status == .completed { model.toast("Worker summary ready") }
                    else if updated.status == .failed { model.toast("Summary failed. Open its run for details.") }
                } catch {
                    model.reload()
                    if model.item(AgentRun.self, id: receipt.agentRunID)?.status != .cancelled { model.report(error) }
                }
            }
        } catch {
            submitted = false
            self.error = error.localizedDescription
        }
    }
}
