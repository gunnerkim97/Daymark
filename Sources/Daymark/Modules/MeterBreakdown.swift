import SwiftUI
import DaymarkCore

struct MeterBreakdown: View {
    @EnvironmentObject private var model: Workspace
    let runs: [AgentRun]
    let route: MeterRoute?
    let exporting: Bool
    let export: () -> Void
    @State private var grouping = MeterGrouping.agent
    @State private var expanded: String?
    @State private var showingCoverage = false

    var body: some View {
        let summary = MeterSummary(runs)
        let totals = summary.totals
        let buckets = grouping.groups(runs)
        let names = groupNames(buckets)
        let duplicates = Set(Dictionary(grouping: names.values, by: { $0 }).filter { $0.value.count > 1 }.keys)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Run details").font(.system(size: 15, weight: .semibold))
                if let route {
                    InfoTag(route.title, symbol: route.symbol, color: route.tint)
                } else { InfoTag("All routes", symbol: "square.grid.2x2") }
                Spacer(minLength: 4)
                Button(exporting ? "Saving…" : "Export CSV…", systemImage: "square.and.arrow.up", action: export)
                    .disabled(exporting)
                    .help("Export measurements for these \(runs.count) runs without prompts, output, names or credentials.")
            }
            HStack(alignment: .top, spacing: 12) {
                quantity("Runs", totals.runs.formatted(), "\(totals.completed) complete")
                quantity("Total tokens", totals.metered == 0 ? "—" : totals.totalTokens.formatted(),
                         "\(totals.metered) of \(totals.runs) metered")
                quantity("Cached tokens", summary.cacheReports == 0 ? "—" : totals.cachedInputTokens.formatted(),
                         summary.cacheReadShare.map { "\($0.formatted(.percent.precision(.fractionLength(0...1)))) of input" } ?? "tokens")
                quantity("Est. USD", summary.value(.estimatedUSD)?.agentDollars ?? "—",
                         "\(totals.priced) of \(totals.runs) priced")
            }
            Button {
                showingCoverage.toggle()
            } label: {
                Label("Measurement coverage", systemImage: showingCoverage ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12.5)).foregroundStyle(.mutedInk)
                    .padding(.vertical, 2).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showingCoverage ? "Expanded" : "Collapsed")
            if showingCoverage {
                coverage(summary).font(.system(size: 12.5)).foregroundStyle(.mutedInk)
            }
            Divider()
            HStack(spacing: 4) {
                Text("Group by").font(.system(size: 13, weight: .medium)).fixedSize()
                Spacer(minLength: 0)
                Picker("Group by", selection: $grouping) {
                    ForEach(MeterGrouping.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 364)
            }
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(buckets) { group in
                    if group.id != buckets.first?.id { Divider() }
                    let name = names[group.id] ?? "Unknown"
                    groupButton(group, name: name, duplicate: duplicates.contains(name))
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
        let runs = "\(totals.runs) \(totals.runs == 1 ? "run" : "runs")"
        return VStack(alignment: .leading, spacing: 7) {
            VStack(spacing: 6) {
                coverageLine("Input tokens", value: totals.metered > 0 ? totals.inputTokens.formatted() : "—")
                coverageLine("Output tokens", value: totals.metered > 0 ? totals.outputTokens.formatted() : "—")
                coverageLine("Cache reads", value: "\(summary.cacheReports) of \(runs) reported")
                coverageLine("Cache writes", value: summary.writeReports == 0 ? "—" : "\(summary.cacheWrites.formatted()) tokens across \(summary.writeReports) of \(runs)")
                coverageLine("Unknown cost", value: "\(totals.runs - totals.priced) of \(runs)")
            }
            .padding(12)
            .background(.wash.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
            Text("Totals require both input and output. Cache tokens are part of input. The read share uses only inputs with reported cache reads.")
            Text("Estimates use saved prices or reported values. A coding plan’s actual charges and remaining allowance are available from the provider.")
        }.monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
    }

    private func coverageLine(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).fontWeight(.medium).foregroundStyle(.ink)
        }.accessibilityElement(children: .combine)
    }

    private func groupButton(_ group: MeterGroup, name: String, duplicate: Bool) -> some View {
        let totals = group.summary.totals
        let opened = group.id == expanded
        return Button {
            expanded = opened ? nil : group.id
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: opened ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold)).frame(width: 10, height: 17).foregroundStyle(.mutedInk)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(name).fontWeight(.medium).lineLimit(1).help(name)
                        if duplicate, let identifier = identifier(group) {
                            Text(identifier).font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.mutedInk).fixedSize()
                        }
                    }
                    TagFlow {
                        ForEach(AgentProvider.allCases.filter { provider in group.runs.contains { $0.provider == provider } }, id: \.self) { provider in
                            let route = MeterRoute(provider)
                            InfoTag(grouping == .provider || name == provider.label ? route.title : provider.label, symbol: route.symbol, color: route.tint, dense: true)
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

    private func identifier(_ group: MeterGroup) -> String? {
        guard let run = group.runs.first else { return nil }
        let id: UUID?
        switch grouping {
        case .task: id = run.taskID
        case .agent: id = run.teamMemberID ?? run.profileID
        case .connection: id = run.profileID
        case .provider: id = nil
        }
        return id.map { String($0.uuidString.prefix(6)) }
    }

    private func groupNames(_ groups: [MeterGroup]) -> [String: String] {
        func index(_ entries: [(UUID, String)]) -> [UUID: String] {
            Dictionary(entries, uniquingKeysWith: { first, _ in first })
        }
        let tasks = grouping == .task && model.enabled(.tasks) ? index(model.items(WorkItem.self).map { ($0.id, $0.title) }) : [:]
        let profiles = grouping == .connection || grouping == .agent ? index(model.items(AgentProfile.self).map { ($0.id, $0.name) }) : [:]
        let team = grouping == .agent ? index(model.items(TeamMember.self).map { ($0.id, $0.name) }) : [:]
        var names = [String: String]()
        for group in groups {
            guard let run = group.runs.first else { continue }
            switch grouping {
            case .agent:
                if let id = run.teamMemberID {
                    names[group.id] = team[id] ?? run.teamMemberName ?? "Former member"
                    continue
                }
                fallthrough
            case .connection: names[group.id] = run.profileID.flatMap { profiles[$0] } ?? run.agent
            case .provider: names[group.id] = run.provider.label
            case .task:
                if let id = run.taskID { names[group.id] = model.enabled(.tasks) ? tasks[id] ?? "Removed task" : "Linked task" }
                else { names[group.id] = "Independent runs" }
            }
        }
        return names
    }

    private func runLink(_ run: AgentRun) -> some View {
        let usage = MeterReport.measurements(of: run)
        return Button { model.go(.agents, id: run.id) } label: {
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
                    if let title = run.taskTitle(in: model), title != run.title { InfoTag(title, symbol: "checkmark.square", dense: true) }
                }
                HStack(alignment: .top, spacing: 8) {
                    Fact(label: "Input tokens", value: usage.inputTokens?.formatted() ?? "—", symbol: "arrow.down")
                    Fact(label: "Output tokens", value: usage.outputTokens?.formatted() ?? "—", symbol: "arrow.up")
                    Fact(label: "Cached tokens", value: usage.cachedInputTokens?.formatted() ?? "—", symbol: "tray")
                    Fact(label: "Est. USD", value: usage.estimatedCostUSD?.agentDollars ?? "—", symbol: "dollarsign.circle")
                }.labelStyle(.titleOnly).lineLimit(1).minimumScaleFactor(0.9)
            }
            .padding(12)
            .background(.wash.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(run.title)\nInput, output and cache reads are in tokens.")
    }
}
