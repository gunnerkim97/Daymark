import SwiftUI
import DaymarkCore

struct AnswerComparisonEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let report: AnswerComparison.Report
    @State private var profile: UUID?
    @State private var goal = AnswerComparison.Goal.brief
    @State private var focus = ""
    @State private var reviewed: AnswerComparison.Preview?
    @State private var adding: AgentProfile?
    @State private var issue: String?
    @State private var submitted = false

    init(report: AnswerComparison.Report, profile: UUID? = nil, reviewed: AnswerComparison.Preview? = nil) {
        self.report = report
        _profile = State(initialValue: profile)
        _reviewed = State(initialValue: reviewed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(reviewed == nil ? "Synthesize answers" : "Review request").font(.title2.bold())
                Spacer()
                InfoTag("\(report.answers.count) sources", symbol: "text.quote", color: .iris)
            }
            if let reviewed { review(reviewed) }
            else { options }
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.coral).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).help(issue)
            }
            Divider()
            HStack(spacing: 9) {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if reviewed != nil {
                    Button("Back") { self.reviewed = nil; issue = nil }
                    Button("Send request") { submit() }.buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command).disabled(submitted || !model.enabled(.agents))
                } else {
                    Button("Review request") { preview() }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(profile == nil || !model.enabled(.agents) || focus.count > AnswerComparison.focusLimit)
                }
            }
        }
        .padding(22).frame(width: 544)
        .sheet(item: $adding) { candidate in
            AgentConnectionEditor(profile: candidate) { saved in profile = saved.id }
        }
    }

    private var options: some View {
        let profiles = model.items(AgentProfile.self)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 11) {
                if profiles.isEmpty {
                    AgentProviderMenu { adding = AgentProfile(provider: $0) }
                } else {
                    Picker("Send to", selection: $profile) {
                        Text("Choose a connection").tag(nil as UUID?)
                        ForEach(profiles) { connection in
                            Text(connection.name + " (" + connection.modelLabel + ")").tag(Optional(connection.id))
                        }
                    }
                }
                Picker("Goal", selection: $goal) {
                    ForEach(AnswerComparison.Goal.allCases, id: \.self) { value in Text(value.label).tag(value) }
                }.pickerStyle(.segmented).labelsHidden()
                Text(goal.instruction).font(.callout).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Optional focus, such as cost or timing", text: $focus, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...2)
                if focus.count > AnswerComparison.focusLimit {
                    Text("Use at most \(AnswerComparison.focusLimit) characters.")
                        .font(.callout).foregroundStyle(.coral)
                }
            }.panel(padding: 14)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(report.answers) { answer in
                    HStack(spacing: 9) {
                        AnswerLetter(label: answer.reference.label)
                        Text(answer.run.teamMemberName ?? answer.run.agent).lineLimit(1).fontWeight(.medium)
                        Spacer()
                        InfoTag(answer.isExcerpt ? "Passage" : "Full answer", color: .mutedInk, dense: true)
                        Text("\(answer.reference.count.formatted()) chars").monospacedDigit().font(.callout)
                            .frame(width: 80, alignment: .trailing)
                    }
                }
            }
            Text("Only labeled passages and your instructions are included. Names, tasks, notes and past requests are omitted unless quoted in the text.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func review(_ value: AnswerComparison.Preview) -> some View {
        let profile = value.profile
        let destination = profile.provider.isCLI ? profile.destination : profile.endpoint
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                InfoTag(profile.name, symbol: profile.provider.teamIcon, color: .iris)
                Text(profile.modelLabel).lineLimit(1).truncationMode(.middle)
                    .font(.callout).foregroundStyle(.mutedInk).help(profile.modelLabel)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    Text(verbatim: destination).font(.callout.weight(.medium)).foregroundStyle(.brand)
                    Divider()
                    Text(verbatim: value.message).lineSpacing(3).font(.system(size: 13))
                }.textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 236).panel(padding: 12)
            let notice = profile.provider.isCLI ? "The CLI may add its own context. " : ""
            Label(notice + "One model call. Charges may apply. The new run keeps these passages even if you remove the originals.", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func preview() {
        guard reviewed == nil, let profile, model.enabled(.agents) else { return }
        do {
            issue = nil
            reviewed = try AnswerComparison.preview(report, profile: profile, goal: goal, focus: focus, in: model.db)
        } catch { issue = error.localizedDescription }
    }

    private func submit() {
        guard let value = reviewed, !submitted, model.enabled(.agents) else { return }
        do {
            submitted = true
            let run = try AnswerComparison.prepare(value, digest: value.digest, in: model.db)
            model.reload()
            dismiss()
            model.go(.agents, id: run.id)
            guard !model.isPreview else { return }
            Task { @MainActor in
                do {
                    let updated = try await AgentService(database: model.db).execute(run.id)
                    model.reload()
                    if updated.status == .completed { model.toast("Synthesis ready") }
                    else if updated.status == .failed { model.toast("Synthesis failed. Open its run for details.") }
                } catch {
                    model.reload()
                    if model.item(AgentRun.self, id: run.id)?.status != .cancelled { model.report(error) }
                }
            }
        } catch {
            submitted = false
            issue = error.localizedDescription
        }
    }
}
