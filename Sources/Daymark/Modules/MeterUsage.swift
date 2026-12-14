import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct MeterUsage: View {
    let runs: [AgentRun]
    private enum Mode: String, CaseIterable {
        case activity = "Activity", insights = "Insights", files = "Session files"
    }
    @State private var mode = Mode.activity

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Usage view", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            switch mode {
            case .activity: AgentUsagePage(runs: runs)
            case .insights: MeterInsights(runs: runs)
            case .files: UsageImportPage()
            }
        }
    }
}

extension MeterMetric {
    var title: String {
        switch self {
        case .runs: return "Runs"
        case .tokens: return "Tokens"
        case .estimatedUSD: return "Est. USD"
        }
    }

    func display(_ value: Double?) -> String {
        guard let value else { return "—" }
        return self == .estimatedUSD ? value.agentDollars : value.formatted(.number.precision(.fractionLength(0)))
    }
}

extension MeterRoute {
    var title: String {
        switch self {
        case .cli: return "Coding CLIs"
        case .api: return "APIs"
        case .local: return "Local servers"
        case .external: return "External workers"
        }
    }

    var tint: Color {
        switch self {
        case .cli: return .iris
        case .api: return .brand
        case .local: return .tide
        case .external: return .amber
        }
    }

    var symbol: String {
        switch self {
        case .cli: return "terminal"
        case .api: return "network"
        case .local: return "desktopcomputer"
        case .external: return "arrow.triangle.branch"
        }
    }
}

struct MeterInsights: View {
    @EnvironmentObject private var model: Workspace
    let runs: [AgentRun]
    @State private var window = MeterWindow.week
    @State private var route: MeterRoute?
    @State private var metric = MeterMetric.runs
    @State private var exporting = false

    var body: some View {
        let report = MeterReport(runs: runs, window: window, now: model.now)
        let rows = report.filtered(by: route)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                trends(report)
                if !rows.isEmpty {
                    MeterBreakdown(runs: rows, route: route, exporting: exporting) { export(report) }
                } else if let route {
                    HStack {
                        Text("No runs this period for \(route.title.lowercased()).")
                            .foregroundStyle(.mutedInk)
                        Spacer()
                        Button("Show all routes") { self.route = nil }
                    }.panel()
                }
                MeterTargets(runs: runs)
            }.padding(.bottom, 8)
        }
        .onChange(of: window) { route = nil }
    }

    private func trends(_ report: MeterReport) -> some View {
        let high = report.comparisons.flatMap { [$0.current.value(metric), $0.previous.value(metric)] }
            .compactMap { $0 }.max() ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Usage by route").font(.system(size: 15, weight: .semibold))
                Spacer()
                Picker("Period", selection: $window) {
                    ForEach(MeterWindow.allCases, id: \.self) { Text("Last \($0.rawValue) days").tag($0) }
                }.labelsHidden().fixedSize()
            }
            if report.comparisons.isEmpty {
                EmptyPanel("No runs to compare", symbol: "chart.bar",
                           message: "Try another period or start a run. Local and remote runs will appear separately.")
                    .frame(height: 140)
            } else {
                HStack {
                    Picker("Compare", selection: $metric) {
                        ForEach(MeterMetric.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    Spacer()
                    if route != nil {
                        Button("Clear filter", systemImage: "xmark.circle.fill") { route = nil }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }
                HStack(spacing: 12) {
                    Text("Select a route to filter").font(.system(size: 12)).foregroundStyle(.mutedInk)
                    Spacer(minLength: 0)
                    dates("Current", report.current)
                    dates("Previous", report.previous)
                }
                ForEach(report.comparisons) { item in
                    comparison(item, high: high)
                }
                Divider()
                Text(legend)
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.panel()
    }

    private var legend: String {
        switch metric {
        case .runs: return "Current includes today so far. Counts cover runs created in Daymark. A coding CLI can use a plan or API billing and make several requests in one run."
        case .tokens: return "Counts input and output together. Only runs reporting both count toward tokens. A dash means no measurement."
        case .estimatedUSD: return "Saved prices and worker reports provide partial estimates. A CLI estimate may reflect equivalent API prices. Only your provider can confirm charges or plan limits."
        }
    }

    private func dates(_ title: String, _ range: Range<Date>) -> some View {
        let start = range.lowerBound.formatted(.dateTime.month(.abbreviated).day())
        let end = range.upperBound.addingTimeInterval(-1).formatted(.dateTime.month(.abbreviated).day())
        return VStack(alignment: .trailing, spacing: 3) {
            Text(title).fontWeight(.medium)
            Text("\(start) – \(end)").foregroundStyle(.mutedInk)
        }
        .font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.75)
        .frame(width: 108, alignment: .trailing)
    }

    private func comparison(_ item: MeterComparison, high: Double) -> some View {
        let selected = item.route == route
        let color = item.route.tint
        let current = item.current.value(metric)
        let previous = item.previous.value(metric)
        return Button {
            route = selected ? nil : item.route
        } label: {
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: selected ? "checkmark.circle.fill" : item.route.symbol)
                        .frame(width: 16)
                    Text(item.route.title).fontWeight(.medium)
                }.foregroundStyle(color).frame(minWidth: 128, alignment: .leading)
                VStack(spacing: 4) {
                    bar(current, high: high, color: color)
                    bar(previous, high: high, color: .mutedInk.opacity(0.48))
                }.accessibilityHidden(true)
                measure(item.current, current: true)
                measure(item.previous, current: false)
            }
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 7).fill(selected ? color.opacity(0.09) : .clear)
                    .padding(.horizontal, -7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.route.title), \(metric.title), current \(metric.display(current)), previous \(metric.display(previous))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(selected ? "Show all routes" : "View \(item.route.title.lowercased()) below")
    }

    private func bar(_ value: Double?, high: Double, color: Color) -> some View {
        GeometryReader { proxy in
            Capsule().fill(color)
                .frame(width: high > 0 ? proxy.size.width * CGFloat((value ?? 0) / high) : 0)
        }.frame(height: 5)
    }

    private func measure(_ summary: MeterSummary, current: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(metric.display(summary.value(metric)))
                .font(.system(size: 14, weight: current ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(current ? Color.ink : .mutedInk)
            if metric != .runs, summary.totals.runs > 0 {
                Text("\(summary.reporting(metric)) of \(summary.totals.runs) \(summary.totals.runs == 1 ? "run" : "runs")")
                    .font(.system(size: 11.5)).foregroundStyle(.mutedInk)
            }
        }.lineLimit(1).minimumScaleFactor(0.7).frame(width: 108, alignment: .trailing)
    }

    private func export(_ report: MeterReport) {
        let selected = route
        let count = report.filtered(by: selected).count
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Daymark-usage-\(window.rawValue)d.csv"
        panel.title = "Export usage measurements"
        panel.message = "Save \(count) \(count == 1 ? "run" : "runs") from the last \(window.rawValue) days (\(selected?.title ?? "all routes")). Includes UTC times, routes, providers, statuses, tokens and USD estimates. Excludes prompts, replies, names, identifiers and credentials."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let database = model.db.url
        exporting = true
        Task { @MainActor in
            defer { exporting = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try report.writeCSV(route: selected, to: url, protecting: database)
                }.value
                model.toast("Saved usage measurements")
            } catch { model.report(error) }
        }
    }
}
