import SwiftUI
import DaymarkCore

struct MeterBreakdown: View {
    @EnvironmentObject private var model: Workspace
    let runs: [AgentRun]
    let route: MeterRoute?
    let export: () -> Void
    @State private var grouping = MeterGrouping.agent
    @State private var expanded: String?

    var body: some View {
        let summary = MeterSummary(runs)
        let totals = summary.totals
        let buckets = grouping.groups(runs)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Run details").font(.system(size: 15, weight: .semibold))
                if let route {
                    InfoTag(route.title, symbol: route.symbol, color: route.tint)
                } else { InfoTag("All routes", symbol: "square.grid.2x2") }
                Spacer(minLength: 4)
                Button("Export CSV…", systemImage: "square.and.arrow.up", action: export)
                    .help("Export measurements for these \(runs.count) runs without prompts, output, names or credentials.")
            }
            HStack(alignment: .top, spacing: 12) {
                quantity("Runs", totals.runs.formatted(), "\(totals.completed) complete")
                quantity("Total tokens", totals.metered == 0 ? "—" : totals.totalTokens.formatted(),
                         "\(totals.metered) of \(totals.runs) metered")
                quantity("Cache reads", summary.cacheReports == 0 ? "—" : totals.cachedInputTokens.formatted(),
                         summary.cacheReadShare.map { "\($0.formatted(.percent.precision(.fractionLength(0...1)))) of input" } ?? "tokens")
                quantity("Est. USD", summary.value(.estimatedUSD)?.agentDollars ?? "—",
                         "\(totals.priced) of \(totals.runs) priced")
            }
            DisclosureGroup("Measurement coverage") {
                coverage(summary)
            }
            .font(.system(size: 12.5)).foregroundStyle(.mutedInk)
            Divider()
            HStack {
                Text("Group by").font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("Group by", selection: $grouping) {
                    ForEach(MeterGrouping.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(buckets) { group in
                    if group.id != buckets.first?.id { Divider() }
                    groupButton(group)
                    if expanded == group.id {
                        ForEach(group.runs) { run in runLink(run) }
                    }
                }
            }
        }
        .panel()
        .onChange(of: grouping) { expanded = nil }
        .onChange(of: route) { expanded = nil }
    }

    private func quantity(_ label: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            Text(value).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65).help(value)
            Text(detail).font(.system(size: 12)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func coverage(_ summary: MeterSummary) -> some View {
        let totals = summary.totals
        return VStack(alignment: .leading, spacing: 7) {
            LabeledContent("Input tokens", value: totals.metered > 0 ? totals.inputTokens.formatted() : "—")
            LabeledContent("Output tokens", value: totals.metered > 0 ? totals.outputTokens.formatted() : "—")
            LabeledContent("Cache reads", value: "\(summary.cacheReports) of \(totals.runs) runs reported")
            LabeledContent("Cache writes", value: summary.writeReports == 0 ? "—" : "\(summary.cacheWrites.formatted()) tokens in \(summary.writeReports) runs")
            LabeledContent("Unknown cost", value: "\(totals.runs - totals.priced) of \(totals.runs) runs")
            Text("Totals require both input and output. Cache tokens are part of input. The read share uses only inputs with reported cache reads.")
            Text("Estimates use saved prices or reported values. A coding plan’s actual charges and remaining allowance are available from the provider.")
        }.monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
    }

    private func groupButton(_ group: MeterGroup) -> some View {
        let totals = group.summary.totals
        let opened = group.id == expanded
        let name = title(group)
        return Button {
            expanded = opened ? nil : group.id
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: opened ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold)).frame(width: 10, height: 17).foregroundStyle(.mutedInk)
                VStack(alignment: .leading, spacing: 6) {
                    Text(name).fontWeight(.medium).lineLimit(1).help(name)
                    TagFlow {
                        ForEach(AgentProvider.allCases.filter { provider in group.runs.contains { $0.provider == provider } }, id: \.self) { provider in
                            let route = MeterRoute(provider)
                            InfoTag(grouping == .provider ? route.title : provider.label, symbol: route.symbol, color: route.tint, dense: true)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(totals.metered == 0 ? "No token data" : "\(totals.totalTokens.formatted()) tokens")
                        .fontWeight(.medium)
                    Text("\(totals.metered) of \(totals.runs) metered")
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                VStack(alignment: .trailing, spacing: 6) {
                    Text(totals.priced == 0 ? "No estimate" : "Est. \(totals.estimatedCostUSD.agentDollars)")
                    Text("\(totals.priced) of \(totals.runs) priced")
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                }.frame(minWidth: 95, alignment: .trailing)
            }.monospacedDigit().padding(.vertical, 2).contentShape(Rectangle())
        }.buttonStyle(.plain).help(opened ? "Hide runs for \(name)" : "Show runs for \(name)")
    }

    private func title(_ group: MeterGroup) -> String {
        guard let run = group.runs.first else { return "" }
        switch grouping {
        case .agent:
            if let id = run.teamMemberID {
                return model.item(TeamMember.self, id: id)?.name ?? run.teamMemberName ?? "Former member"
            }
            fallthrough
        case .connection:
            if let id = run.profileID, let name = model.item(AgentProfile.self, id: id)?.name { return name }
            return run.agent
        case .provider: return run.provider.label
        case .task:
            guard run.taskID != nil else { return "Independent runs" }
            return model.enabled(.tasks) ? run.taskTitle(in: model) ?? "Removed task" : "Linked task"
        }
    }

    private func runLink(_ run: AgentRun) -> some View {
        Button { model.go(.agents, id: run.id) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Image(systemName: run.status.symbol).foregroundStyle(run.status.tint)
                        .accessibilityLabel(run.status.label)
                    Text(run.title).lineLimit(1).fontWeight(.medium)
                    Spacer(minLength: 0)
                    Text(run.createdAt, format: .dateTime.month().day().hour().minute())
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                }
                TagFlow {
                    InfoTag(run.provider.label, color: MeterRoute(run.provider).tint, dense: true)
                    if !run.model.isEmpty { InfoTag(run.model, color: .mutedInk, dense: true) }
                    if let name = run.teamMemberName { InfoTag(name, symbol: "person", color: .iris, dense: true) }
                    if let title = run.taskTitle(in: model) { InfoTag(title, symbol: "checkmark.square", dense: true) }
                }
                HStack(alignment: .top, spacing: 8) {
                    Fact(label: "Input", value: run.usage.inputTokens?.formatted() ?? "—", symbol: "arrow.down")
                    Fact(label: "Output", value: run.usage.outputTokens?.formatted() ?? "—", symbol: "arrow.up")
                    Fact(label: "Cache reads", value: run.usage.cachedInputTokens?.formatted() ?? "—", symbol: "tray")
                    Fact(label: "Est. USD", value: run.usage.estimatedCostUSD?.agentDollars ?? "—", symbol: "dollarsign.circle")
                }
            }
            .padding(12)
            .background(.wash.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(run.title)\nInput, output and cache reads are in tokens.")
    }
}
