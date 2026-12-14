import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct MeterUsage: View {
    let runs: [AgentRun]
    @State private var insights = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Usage view", selection: $insights) {
                Text("Activity").tag(false)
                Text("Insights").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            if insights { MeterInsights(runs: runs) }
            else { AgentUsagePage(runs: runs) }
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

    var body: some View {
        let report = MeterReport(runs: runs, window: window, now: model.now)
        let rows = report.filtered(by: route)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                trends(report)
                if !rows.isEmpty {
                    MeterBreakdown(runs: rows, route: route) { export(report) }
                } else if let route {
                    Button("Show all routes", systemImage: "arrow.uturn.backward") { self.route = nil }
                        .help("No \(route.title.lowercased()) runs in the current period.")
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
                    Text("Filter run details").font(.system(size: 12)).foregroundStyle(.mutedInk)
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
        case .runs: return "Current includes today so far. Runs count once when created, even if cancelled. A CLI run can make multiple requests."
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
            .background(selected ? color.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 7))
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
                Text("\(summary.reporting(metric)) of \(summary.totals.runs) runs")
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
        panel.message = "Save \(count) runs from the last \(window.rawValue) days (\(selected?.title ?? "all routes")). Includes UTC times, routes, providers, statuses, tokens and USD estimates. Excludes prompts, replies, names, identifiers and credentials."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(report.csv(route: selected).utf8).write(to: url, options: .atomic)
            model.toast("Saved usage measurements")
        } catch { model.report(error) }
    }
}
