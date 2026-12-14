import SwiftUI
import DaymarkCore

struct TrialMetric: View {
    @EnvironmentObject private var model: Workspace
    let report: TrialReport
    let filter: TrialFilter
    var tint = Color.brand

    var body: some View {
        let count = report.cases(filter).count
        Button { model.openTrial(report, filter: filter) } label: {
            HStack(spacing: 5) {
                Text(filter.label).lineLimit(1).minimumScaleFactor(0.84)
                Spacer(minLength: 1)
                Text("\(count)").font(.system(size: 15, weight: .semibold)).monospacedDigit()
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 36)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(tint).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open \(filter.label.lowercased())")
            .accessibilityElement(children: .combine)
            .accessibilityLabel(filter.label).accessibilityValue("\(count) \(count == 1 ? "case" : "cases")")
    }
}

struct TrialProgress: View {
    let report: TrialReport

    var body: some View {
        let draft = report.trial.phase == .draft
        VStack(alignment: .leading, spacing: 12) {
            Label(draft ? "Prepare the pairs" : "Blind review", systemImage: draft ? "square.and.pencil" : "eye.slash")
                .font(.headline).foregroundStyle(.iris)
            if draft {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(TrialArm.allCases, id: \.self) { arm in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(arm.label).foregroundStyle(.mutedInk).font(.caption)
                            Text(verbatim: report.trial.plan[arm].name).fontWeight(.medium)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            HStack {
                TrialMetric(report: report, filter: .outcome(.ready))
                TrialMetric(report: report, filter: draft ? .all : .reviewed, tint: .iris)
                TrialMetric(report: report, filter: .incomplete, tint: .amber)
            }
            Text(guidance).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }

    private var guidance: String {
        if report.trial.phase == .draft {
            if !report.cases(.outcome(.changed)).isEmpty {
                return "Replace unavailable answers or mark them missing before freezing. An input, candidate or source changed."
            }
            return "Open any case to edit. Starting locks the setup and shuffles the sides of each complete pair."
        }
        if report.cases(.outcome(.ready)).isEmpty {
            return "Check your grades before revealing the results. Incomplete cases stay outside the comparison."
        }
        return "A and B can switch between cases. Reopen any reviewed pair to adjust the grade before revealing results."
    }
}

struct TrialCases: View {
    @EnvironmentObject private var model: Workspace
    let report: TrialReport
    let filter: TrialFilter
    let open: (TrialRow) -> Void

    var body: some View {
        let rows = report.cases(filter)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(filter.label).font(.headline)
                Spacer()
                Menu("Filter cases") {
                    Button("All cases") { model.openTrial(report, filter: .all) }
                    if report.trial.phase != .draft {
                        Button("Reviewed") { model.openTrial(report, filter: .reviewed) }
                    }
                    Button("Incomplete") { model.openTrial(report, filter: .incomplete) }
                    Divider()
                    ForEach(TrialOutcome.allCases, id: \.self) { result in
                        if !report.cases(.outcome(result)).isEmpty {
                            Button(result.label) { model.openTrial(report, filter: .outcome(result)) }
                        }
                    }
                }.fixedSize()
            }
            if rows.isEmpty {
                Text("No cases in this group.").foregroundStyle(.mutedInk).padding(.vertical, 10)
            }
            ForEach(rows) { row in
                Divider()
                Button { open(row) } label: {
                    HStack(spacing: 10) {
                        Text("\(row.index + 1)").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                            .frame(width: 22, alignment: .trailing).accessibilityLabel("Case \(row.index + 1)")
                        Text(verbatim: report.trial.plan.cases[row.index].input)
                            .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        if let arm = measured {
                            Text(measurement(row, arm)).monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
                        }
                        InfoTag(row.outcome.singular, color: row.outcome.tint)
                            .frame(width: 108, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }.frame(minHeight: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open case \(row.index + 1)")
            }
        }.panel()
    }

    private var measured: TrialArm? {
        switch filter {
        case .tokens(let arm), .cost(let arm): arm
        default: nil
        }
    }

    private func measurement(_ row: TrialRow, _ arm: TrialArm) -> String {
        if case .tokens = filter { return row.usage(arm)?.totalTokens?.formatted() ?? "—" }
        return row.usage(arm)?.estimatedCostUSD?.formatted(.currency(code: "USD").precision(.fractionLength(2...6))) ?? "—"
    }
}

struct TrialResults: View {
    @EnvironmentObject private var model: Workspace
    let report: TrialReport
    @State private var details = false
    @State private var usage = false
    private var trial: BlindTrial { report.trial }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                candidate(.baseline)
                candidate(.challenger)
            }
            HStack {
                TrialMetric(report: report, filter: .outcome(.win), tint: .good)
                TrialMetric(report: report, filter: .outcome(.loss), tint: .coral)
                TrialMetric(report: report, filter: .outcome(.tie), tint: .iris)
            }
            HStack {
                TrialMetric(report: report, filter: .outcome(.rejected), tint: .coral)
                TrialMetric(report: report, filter: .outcome(.abstained), tint: .mutedInk)
                TrialMetric(report: report, filter: .outcome(.identified), tint: .amber)
            }
            HStack {
                TrialMetric(report: report, filter: .outcome(.missing), tint: .mutedInk)
                TrialMetric(report: report, filter: .outcome(.failed), tint: .coral)
                TrialMetric(report: report, filter: .outcome(.changed), tint: .amber)
            }
            Text("Wins and losses follow the challenger. Missing, failed and unavailable pairs are outside the scored set.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            uncertainty
            if trial.approved != nil {
                Label(report.summary == trial.approved ? "Counts shared with tools" : "Sharing paused after a source change",
                      systemImage: "lock.open").font(.caption).foregroundStyle(.amber)
            }
        }.panel()

        VStack(alignment: .leading, spacing: 11) {
            Text("Checks that changed").font(.headline)
            HStack {
                Text("Across scored cases")
                    .frame(maxWidth: .infinity, alignment: .leading)
                column("Better")
                column("Worse")
            }.font(.caption).foregroundStyle(.mutedInk)
            ForEach(trial.plan.checks.indices, id: \.self) { index in
                let check = trial.plan.checks[index]
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: check.question).frame(maxWidth: .infinity, alignment: .leading)
                    if check.required { InfoTag("Required", color: .iris, dense: true) }
                    count(.improved(index), color: .good)
                    count(.regressed(index), color: .coral)
                }
            }
            Text("Better means only the challenger passed. Worse means only the baseline passed. A required miss or critical error disqualifies the answer.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                TrialMetric(report: report, filter: .disqualified(.baseline), tint: .amber)
                TrialMetric(report: report, filter: .disqualified(.challenger), tint: .amber)
            }
            Divider()
            DisclosureGroup("Reported usage", isExpanded: $usage) { usageGrid }
            DisclosureGroup("Candidate instructions", isExpanded: $details) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(TrialArm.allCases, id: \.self) { arm in
                        Text(arm.label).font(.headline)
                        let value = trial.plan[arm].instructions
                        Text(verbatim: value.isEmpty ? "No instructions saved." : value)
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                }.padding(.vertical, 8)
            }
        }.panel()
    }

    private func candidate(_ arm: TrialArm) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(arm.label).foregroundStyle(.mutedInk).font(.callout)
            Text(verbatim: trial.plan[arm].name).font(.system(size: 15, weight: .semibold))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var uncertainty: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                coverage(.all)
                coverage(.scored)
                coverage(.decisive)
            }
            if let interval = report.winInterval {
                let wins = report.cases(.outcome(.win)).count
                let total = report.cases(.decisive).count
                let pct = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))
                Button { model.openTrial(report, filter: .decisive) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Challenger win rate")
                            Spacer()
                            Text(Double(wins) / Double(total), format: pct).fontWeight(.semibold)
                        }
                        HStack {
                            Text("95% interval")
                            Spacer()
                            Text("\(interval.lowerBound.formatted(pct)) – \(interval.upperBound.formatted(pct))")
                        }.foregroundStyle(.mutedInk)
                    }.monospacedDigit().contentShape(Rectangle())
                }.buttonStyle(.plain).padding(.horizontal, 10).help("Inspect the decided cases behind this interval")
                Text("Only outright wins and losses count here. The interval assumes independent cases. A small or handpicked sample can mislead.")
                    .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No outright wins or losses. A win rate needs at least one decided pair.").foregroundStyle(.mutedInk)
            }
        }
    }

    private func coverage(_ filter: TrialFilter) -> some View {
        Button { model.openTrial(report, filter: filter) } label: {
            HStack(spacing: 5) {
                Text(filter.label)
                Spacer(minLength: 2)
                Text("\(report.cases(filter).count)").fontWeight(.semibold).monospacedDigit()
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 24).contentShape(Rectangle())
        }.buttonStyle(.link).help("Inspect \(filter.label.lowercased())")
    }

    private var usageGrid: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("All available answers, including skipped cases and single replies. Choose a total to see measured cases. A dash means unknown.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Candidate").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Tokens")
                    Text("Cases")
                    Text("Est. USD")
                    Text("Cases")
                }.foregroundStyle(.mutedInk).font(.caption)
                ForEach(TrialArm.allCases, id: \.self) { arm in
                    let tokens = report.cases(.tokens(arm))
                    let cost = report.cases(.cost(arm))
                    let amount = cost.compactMap { $0.usage(arm)?.estimatedCostUSD }.reduce(0, +)
                    let total = tokens.compactMap { $0.usage(arm)?.totalTokens }.reduce(0, +)
                    GridRow {
                        Text(arm.label).frame(maxWidth: .infinity, alignment: .leading)
                        usageLink(.tokens(arm), tokens.isEmpty ? "—" : total.formatted())
                        usageLink(.tokens(arm), "\(tokens.count)")
                        usageLink(.cost(arm), cost.isEmpty ? "—" : amount.formatted(.number.precision(.fractionLength(2...6))))
                        usageLink(.cost(arm), "\(cost.count)")
                    }
                }
            }.monospacedDigit()
        }.padding(.vertical, 8)
    }

    private func usageLink(_ filter: TrialFilter, _ title: String) -> some View {
        Button(title) { model.openTrial(report, filter: filter) }.buttonStyle(.link)
            .help(filter.label).accessibilityLabel("\(filter.label), \(title)")
    }

    private func column(_ text: String) -> some View {
        Text(text).frame(width: 63, alignment: .trailing)
    }

    private func count(_ filter: TrialFilter, color: Color) -> some View {
        let n = report.cases(filter).count
        return Button { model.openTrial(report, filter: filter) } label: {
            column("\(n)").fontWeight(.medium).monospacedDigit().foregroundStyle(color)
                .frame(minHeight: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(filter.label).accessibilityLabel(filter.label).accessibilityValue("\(n)")
    }
}
