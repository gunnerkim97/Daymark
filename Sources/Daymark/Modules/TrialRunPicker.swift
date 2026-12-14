import DaymarkCore
import SwiftUI

struct TrialRunPicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let arm: TrialArm
    let candidate: TrialCandidate
    let input: String
    let attach: (TrialAnswer) -> Void
    @State private var query = ""
    @State private var selection: TrialRunReview?
    @State private var confirmed = false
    @State private var issue: String?
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(selection == nil ? "Choose a completed run" : "Review the link").font(.title2.weight(.semibold))
                Spacer()
                InfoTag(arm.label, color: .iris)
            }
            Text(verbatim: candidate.name).fontWeight(.medium).lineLimit(2)
            if !model.enabled(.trials) || !model.enabled(.agents) {
                unavailable
            } else if let selection {
                if (try? model.trialService.preview(selection.run.id, input: input, candidate: candidate)) == selection {
                    review(selection)
                } else { unavailable }
            } else { list }
            if let issue { Text(issue).foregroundStyle(.coral).font(.callout) }
            Divider()
            HStack {
                if selection != nil {
                    Button("Back") {
                        selection = nil
                        confirmed = false
                        issue = nil
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let selection {
                    Button("Link this run") {
                        do {
                            attach(try model.trialService.approve(selection))
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    }.disabled(!confirmed || (try? model.trialService.preview(
                        selection.run.id, input: input, candidate: candidate)) != selection)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.padding(19).frame(width: 536, height: 482)
    }

    private var unavailable: some View {
        EmptyPanel("Run unavailable", symbol: "eye.slash", message: "This source changed or access ended. Choose another run.")
    }

    @ViewBuilder private var list: some View {
        let exclusions = model.memoryPolicy?.exclusions ?? []
        let summaries = Set(model.items(WorkerSummary.self).map(\.id))
        let matches = model.items(AgentRun.self).filter { run in
            TrialService.eligible(run) && !exclusions.contains(MemorySourceKey(run)) && !summaries.contains(run.id) &&
            (query.isEmpty || [run.title, run.agent, run.model, run.id.uuidString].contains { $0.localizedCaseInsensitiveContains(query) })
        }
        TextField("Search title, connection, model or run ID", text: $query).textFieldStyle(.roundedBorder)
            .focused($searching).onAppear { searching = true }
        if matches.isEmpty {
            EmptyPanel("No eligible runs here", symbol: "bubble.left.and.bubble.right",
                       message: "Try a different search or paste the answer into the draft. Only completed, ordinary replies up to 64,000 UTF-8 bytes qualify.")
        } else {
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(matches) { run in
                        Button {
                            do {
                                selection = try model.trialService.preview(run.id, input: input, candidate: candidate)
                                issue = nil
                            } catch { issue = error.localizedDescription }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: run.title).fontWeight(.medium).lineLimit(1)
                                    TagFlow {
                                        InfoTag(run.agent, color: .iris, dense: true)
                                        if !run.model.isEmpty { InfoTag(run.model, color: .mutedInk, dense: true) }
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text(run.updatedAt, format: .dateTime.month().day().hour().minute())
                                    .font(.caption).foregroundStyle(.mutedInk).monospacedDigit()
                                Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                            }.panel(padding: 11).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder private func review(_ review: TrialRunReview) -> some View {
        let run = review.run
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: run.title).fontWeight(.medium)
                TagFlow {
                    InfoTag(run.agent, color: .iris)
                    InfoTag(run.provider.label, color: .tide)
                    if !run.model.isEmpty { InfoTag(run.model, color: .mutedInk) }
                    InfoTag(run.role.label, color: .mutedInk)
                }
                Text(run.id.uuidString).font(.system(.caption, design: .monospaced))
                section("Case input", input)
                section("Recorded prompt", run.prompt.isEmpty ? "No prompt recorded" : run.prompt)
                if run.taskID != nil || !run.noteIDs.isEmpty || run.parentRunID != nil || run.teamBatchID != nil {
                    Text("This run had additional context. The saved prompt alone cannot establish matching inputs.")
                        .font(.callout).foregroundStyle(.amber)
                }
                section("Complete answer", run.output)
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        Text("Link the full reply and reported usage by reference. No prompt or output is copied. Changing, hiding or removing the source makes the pair unavailable.")
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        Toggle("I checked this is the intended candidate and test input.", isOn: $confirmed)
    }

    private func section(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.headline)
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
