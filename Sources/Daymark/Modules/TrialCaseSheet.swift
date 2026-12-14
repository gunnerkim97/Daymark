import DaymarkCore
import SwiftUI

struct TrialCaseSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let report: TrialReport
    let row: TrialRow
    private var trial: BlindTrial { report.trial }
    private var item: TrialCase { trial.plan.cases[row.index] }
    @State private var history = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Case \(row.index + 1)").font(.title2.weight(.semibold))
                Spacer()
                InfoTag(row.outcome.singular, color: row.outcome.tint)
            }
            if model.enabled(.trials), let live = try? model.trialService.report(trial),
               live.rows[row.index].outcome == row.outcome {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(verbatim: item.input).fontWeight(.medium)
                            .fixedSize(horizontal: false, vertical: true)
                        if let reference = item.expectation, !reference.isEmpty {
                            Text("Expected behavior").font(.headline).foregroundStyle(.tide)
                            Text(verbatim: reference).fixedSize(horizontal: false, vertical: true)
                        }
                        if row.outcome == .changed {
                            Label("The pair is unavailable. An answer, permission or input changed. The grade is excluded.",
                                  systemImage: "eye.slash").foregroundStyle(.amber)
                        } else if trial.phase == .grading {
                            Text("An answer is missing or failed. The pair is outside the scores. You can inspect its sources after revealing results.")
                                .foregroundStyle(.mutedInk)
                        } else if trial.phase == .revealed {
                            if row.outcome == .identified || row.outcome == .abstained {
                                Text("This pair was skipped. It contributes no score or win.").foregroundStyle(.mutedInk)
                            }
                            if row.outcome.scored { checks }
                            ForEach(TrialArm.allCases, id: \.self) { answer($0) }
                            if trial.grade(for: row.id) != nil { events }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
                }
            } else {
                EmptyPanel("Source changed", symbol: "eye.slash", message: "Return to the list to review the current result.")
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(18).frame(width: 546, height: 480).navigationTitle("Trial case")
    }

    private var checks: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Check").frame(maxWidth: .infinity, alignment: .leading)
                column("Baseline")
                column("Challenger")
            }.font(.callout).foregroundStyle(.mutedInk)
            ForEach(trial.plan.checks.indices, id: \.self) { i in
                let check = trial.plan.checks[i]
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: check.question).frame(maxWidth: .infinity, alignment: .leading)
                    if check.required { InfoTag("Required", color: .iris, dense: true) }
                    ForEach(TrialArm.allCases, id: \.self) { arm in
                        if let score = row.score(arm) {
                            column(score.passed[i] ? "Pass" : "Fail").foregroundStyle(score.passed[i] ? Color.good : .coral)
                                .accessibilityLabel("\(arm.label), \(score.passed[i] ? "Pass" : "Fail")")
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("Critical error").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(TrialArm.allCases, id: \.self) { arm in
                    column(row.score(arm)?.criticalError == true ? "Yes" : "No")
                }
            }
            HStack {
                Text("Final score").fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(TrialArm.allCases, id: \.self) { arm in
                    if let score = row.score(arm) {
                        column(score.disqualified(by: trial.plan.checks) ? "Disqualified" : "\(score.points) / \(trial.plan.checks.count)")
                            .monospacedDigit().fontWeight(.medium)
                    }
                }
            }
        }.panel(padding: 13)
    }

    private func column(_ label: String) -> some View {
        Text(label).frame(width: 92, alignment: .trailing)
    }

    private func answer(_ arm: TrialArm) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                InfoTag(arm.label, color: .iris)
                if let first = trial.firstArm(afterReveal: row.index), !row.outcome.incomplete {
                    Text(first == arm ? "Shown as A" : "Shown as B").foregroundStyle(.mutedInk).font(.callout)
                }
            }
            Text(verbatim: trial.plan[arm].name).font(.headline)
            switch item[arm]?.source {
            case .supplied(let text, _):
                Text(verbatim: text).textSelection(.enabled)
            case .run(let ref):
                if model.enabled(.agents), let run = try? model.trialService.source(ref) {
                    TagFlow {
                        InfoTag(run.agent, color: .tide)
                        if !run.model.isEmpty { InfoTag(run.model, color: .mutedInk) }
                    }
                    Text(verbatim: run.output).textSelection(.enabled)
                    Button("Open original run", systemImage: "arrow.up.right") {
                        dismiss()
                        model.go(.agents, id: ref.id)
                    }.buttonStyle(.link)
                } else { Text("Source unavailable").foregroundStyle(.amber) }
            case .failed: Text("Run failed").foregroundStyle(.coral)
            case nil: Text("Missing answer").foregroundStyle(.mutedInk)
            }
            if let measured = row.usage(arm) {
                HStack {
                    Fact(label: "Tokens", value: measured.totalTokens?.formatted() ?? "—", symbol: "number")
                    Fact(label: "Estimated USD", value: measured.estimatedCostUSD?.formatted(
                        .number.precision(.fractionLength(2...6))) ?? "—", symbol: "dollarsign.circle")
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }

    private func previous(_ side: String, _ score: TrialScore) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Answer \(side)").fontWeight(.medium)
                if score.criticalError { InfoTag("Critical error", color: .coral, dense: true) }
            }
            ForEach(score.passed.indices, id: \.self) { i in
                HStack {
                    Text(verbatim: trial.plan.checks[i].question).frame(maxWidth: .infinity, alignment: .leading)
                    Text(score.passed[i] ? "Pass" : "Fail").foregroundStyle(score.passed[i] ? Color.good : .coral)
                }
            }
        }.padding(.vertical, 5)
    }

    private var events: some View {
        DisclosureGroup("Grade history", isExpanded: $history) {
            VStack(spacing: 8) {
                ForEach(trial.events.filter { $0.caseID == row.id }.reversed()) { event in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(event.date, format: .dateTime.year().month().day().hour().minute().second()).monospacedDigit()
                            Spacer()
                            switch event.grade {
                            case .scored: Text(event.grade?.verdict(trial.plan.checks)?.label ?? "Unavailable")
                            case .identified: Text("Identity shown")
                            case .abstain: Text("Abstained")
                            case nil: Text("Cleared")
                            }
                        }
                        if case let .scored(a, b) = event.grade {
                            DisclosureGroup("Original marks") {
                                previous("A", a)
                                previous("B", b)
                            }
                        }
                    }.panel(padding: 10)
                }
            }.font(.callout).padding(.vertical, 7)
        }
    }
}

struct TrialShareSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let report: TrialReport
    @State private var issue: String?
    private var trial: BlindTrial { report.trial }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let allowed = trial.approved != nil
            Text(allowed ? "Trial access" : "Share these counts?").font(.title2.weight(.semibold))
            Text("Any connected client with this ID and access to the summary tool can read these counts until you revoke permission. Names, usage, text and case IDs stay hidden.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Text(trial.id.uuidString).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            if let summary = trial.approved ?? report.summary {
                ScrollView {
                    VStack(spacing: 7) {
                        count("All cases", summary.cases, .all).fontWeight(.medium)
                        Divider()
                        ForEach(summary.counts, id: \.0) { result, number in
                            count(result == .win ? "Challenger wins" : (result == .loss ? "Baseline wins" : result.label), number, .outcome(result))
                        }
                    }.panel(padding: 12)
                }
            }
            if trial.approved != nil && trial.approved != report.summary {
                Text("Sharing is paused. A source changed or became unavailable.").foregroundStyle(.amber)
            }
            if let issue { Text(issue).foregroundStyle(.coral) }
            HStack {
                Spacer()
                Button(allowed ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if allowed {
                    Button("Revoke access", role: .destructive) { apply(nil) }
                } else if let summary = report.summary {
                    Button("Share counts") { apply(summary) }.keyboardShortcut(.defaultAction)
                }
            }
        }.padding(18).frame(width: 446, height: 450)
    }

    private func count(_ name: String, _ value: Int, _ filter: TrialFilter) -> some View {
        Button {
            dismiss()
            model.openTrial(report, filter: filter)
        } label: {
            HStack {
                Text(name)
                Spacer()
                Text("\(value)").monospacedDigit().foregroundStyle(.brand)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Close and inspect these cases")
            .disabled(trial.approved != nil && trial.approved != report.summary)
    }

    private func apply(_ approval: TrialSummary?) {
        do {
            try model.trialService.share(approval, in: trial)
            model.reload()
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
