import SwiftUI
import DaymarkCore

private enum UsageWindow: String, CaseIterable {
    case week = "Last 7 days", month = "Last 30 days", all = "All time"
    var count: Int? { self == .week ? 7 : self == .month ? 30 : nil }
}

private enum UsageGrouping: String, CaseIterable {
    case provider = "Provider", connection = "Connection", model = "Model", task = "Task"
    func key(_ run: AgentRun) -> String {
        switch self {
        case .provider: return run.provider.rawValue
        case .task: return run.taskID?.uuidString ?? "unassigned"
        case .connection: return run.agent
        case .model: return run.model.isEmpty ? "Unspecified" : run.model
        }
    }
}

struct AgentUsagePage: View {
    @EnvironmentObject private var model: Workspace
    let runs: [AgentRun]
    @State private var range: UsageWindow = .week
    @State private var group: UsageGrouping = .provider
    @State private var day: String?
    @State private var selected: String?

    private var days: [Date] {
        guard let count = range.count else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: model.now)
        return (0..<count).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
    }

    var body: some View {
        ScrollViewReader { reader in
            activity
                .onChange(of: model.location.section, initial: true) { _, section in
                    guard case .agentUsageModel(let name) = section else { return }
                    range = .week
                    day = nil
                    group = .model
                    selected = name
                }
                .task(id: model.location.section) {
                    guard case .agentUsageModel(let name) = model.location.section else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    reader.scrollTo(name.map { "usage-row-" + $0 } ?? "usage-breakdown", anchor: .top)
                }
        }
    }

    private var activity: some View {
        let days = days
        let start = days.first ?? .distantPast
        let filtered = runs.filter { $0.createdAt >= start }
        let report = AgentUsageReport(runs: filtered)
        let rows = day.map { key in filtered.filter { AgentUsageReport.dayKey($0.createdAt) == key } } ?? filtered
        let snapshot = day == nil ? report : AgentUsageReport(runs: rows)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Activity").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Picker("Period", selection: Binding(get: { range }, set: {
                            range = $0
                            day = nil
                            selected = nil
                        })) {
                            ForEach(UsageWindow.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    if !days.isEmpty && !filtered.isEmpty {
                        chart(days: days, report: report)
                        if let day {
                            Button("Clear \(day)", systemImage: "xmark.circle.fill") { self.day = nil; selected = nil }
                                .buttonStyle(.plain).foregroundStyle(.brand)
                        }
                    }
                    totals(snapshot.totals)
                }.panel()
                if !rows.isEmpty {
                    breakdown(snapshot, runs: rows).id("usage-breakdown")
                } else {
                    EmptyPanel("No runs in this period", symbol: "chart.bar",
                               message: "Choose a different period or start a new run.")
                        .frame(height: 180).panel()
                }
                Text("Usage covers runs recorded in Daymark. Token totals include only fully metered runs. Estimates use saved rates or CLI reports and may differ from your bill.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 3)
            }.padding(.bottom, 8)
        }
    }

    private func totals(_ value: AgentUsageTotals) -> some View {
        HStack(alignment: .top, spacing: 14) {
            metric("Runs", value.runs.formatted(), "\(value.completed) complete")
            metric("Input", value.metered == 0 ? "—" : value.inputTokens.formatted(), "tokens")
            metric("Output", value.metered == 0 ? "—" : value.outputTokens.formatted(), "tokens")
            metric("Est. cost", value.priced == 0 ? "—" : value.estimatedCostUSD.agentDollars, "\(value.priced) priced")
        }
    }

    private func metric(_ title: String, _ amount: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
            Text(amount).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.62)
            Text(unit).font(.system(size: 12)).foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chart(days: [Date], report: AgentUsageReport) -> some View {
        let maximum = max(1, report.byDay.values.map(\.runs).max() ?? 0)
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("Runs by day").font(.system(size: 13, weight: .medium))
                Spacer()
                if let day, let date = days.first(where: { AgentUsageReport.dayKey($0) == day }) {
                    let count = report.byDay[day]?.runs ?? 0
                    Text(date.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(.mutedInk)
                    InfoTag(count == 1 ? "1 run" : "\(count) runs", color: count == 0 ? .mutedInk : .iris)
                }
            }.frame(height: 22)
            HStack(alignment: .bottom, spacing: days.count > 7 ? 3 : 8) {
                ForEach(days, id: \.self) { date in
                    let key = AgentUsageReport.dayKey(date)
                    let count = report.byDay[key]?.runs ?? 0
                    let description = "\(date.formatted(date: .abbreviated, time: .omitted))\n\(count) runs"
                    Button { day = day == key ? nil : key; selected = nil } label: {
                        VStack(spacing: 4) {
                            if days.count == 7 {
                                Text(count.formatted()).font(.system(size: 12, weight: .medium)).monospacedDigit()
                            }
                            RoundedRectangle(cornerRadius: 4)
                                .fill(count == 0 ? Color.line : day == key ? .brand : .iris.opacity(day == nil ? 0.75 : 0.28))
                                .frame(maxWidth: days.count == 7 ? 42 : 18)
                                .frame(height: 60 * CGFloat(count) / CGFloat(maximum))
                            if days.count == 7 { Text(date, format: .dateTime.weekday(.abbreviated)).font(.system(size: 12)).foregroundStyle(.mutedInk) }
                        }.frame(maxWidth: .infinity).frame(height: days.count == 7 ? 104 : 68, alignment: .bottom)
                            .background(day == key ? Color.brand.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(description).accessibilityLabel(description)
                        .accessibilityAddTraits(day == key ? .isSelected : [])
                }
            }
            if days.count > 7, let first = days.first, let last = days.last {
                HStack {
                    Text(first, format: .dateTime.month().day())
                    Spacer()
                    Text(last, format: .dateTime.month().day())
                }.font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
        }
    }

    private func breakdown(_ report: AgentUsageReport, runs: [AgentRun]) -> some View {
        let values = group == .provider ? report.byProvider : group == .task ? report.byTask : group == .connection ? report.byConnection : report.byModel
        let sorted = values.keys.sorted { a, b in
            let x = values[a]?.totalTokens ?? 0, y = values[b]?.totalTokens ?? 0
            return x != y ? x > y : a < b
        }
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Breakdown").font(.system(size: 15, weight: .semibold))
                Spacer()
                Picker("Breakdown", selection: Binding(get: { group }, set: {
                    group = $0
                    selected = nil
                })) {
                    ForEach(UsageGrouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
            }
            ForEach(sorted, id: \.self) { key in
                if let totals = values[key] {
                    Divider()
                    bucket(key, value: totals, total: report.totals.totalTokens).id("usage-row-" + key)
                    if selected == key {
                        ForEach(runs.filter { group.key($0) == key }) { run in
                            Button { model.go(.agents, id: run.id) } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: run.status.symbol).foregroundStyle(run.status.tint)
                                    Text(run.title).lineLimit(1)
                                    Spacer()
                                    Text(run.usage.totalTokens?.formatted() ?? "—").monospacedDigit().foregroundStyle(.mutedInk)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }.padding(.vertical, 3).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.panel()
    }

    private func bucket(_ key: String, value: AgentUsageTotals, total: Int) -> some View {
        Button {
            selected = selected == key ? nil : key
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: selected == key ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.mutedInk).frame(width: 12)
                    Text(display(key)).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(value.metered > 0 ? "\(value.totalTokens.formatted()) tokens" : "No token data").monospacedDigit()
                }
                if total > 0 && value.metered > 0 {
                    ProgressView(value: Double(value.totalTokens), total: Double(total))
                        .tint(.iris).accessibilityLabel("Share of reported tokens")
                }
                HStack {
                    Text("\(value.metered) of \(value.runs) metered")
                    if value.failed > 0 { InfoTag("\(value.failed) failed", symbol: "exclamationmark.circle", color: .coral, dense: true) }
                    Spacer()
                    if value.priced > 0 { Text("Est. \(value.estimatedCostUSD.agentDollars)") }
                }.font(.system(size: 12)).foregroundStyle(.mutedInk)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func display(_ key: String) -> String {
        switch group {
        case .provider: return AgentProvider(rawValue: key)?.label ?? key
        case .task:
            guard let id = UUID(uuidString: key) else { return "Independent runs" }
            return model.enabled(.tasks) ? model.item(WorkItem.self, id: id)?.title ?? "Removed task" : "Linked task"
        case .model, .connection: return key
        }
    }
}
