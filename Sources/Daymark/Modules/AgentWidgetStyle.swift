import DaymarkCore
import SwiftUI

struct ModelUsageSnapshot: Sendable {
    struct Bucket: Identifiable, Sendable {
        let id: String
        let totals: AgentUsageTotals
    }
    let totals: AgentUsageTotals
    let buckets: [Bucket]

    init(runs: [AgentRun], start: Date, calendar: Calendar) {
        let report = AgentUsageReport(runs: runs.filter { $0.createdAt >= start }, calendar: calendar)
        totals = report.totals
        buckets = report.byModel.map { Bucket(id: $0.key, totals: $0.value) }.sorted { lhs, rhs in
            if lhs.totals.totalTokens != rhs.totals.totalTokens { return lhs.totals.totalTokens > rhs.totals.totalTokens }
            return lhs.id < rhs.id
        }
    }
}

struct AgentUsageWidget: View {
    @EnvironmentObject private var model: Workspace
    private struct Key: Equatable {
        let runs: UUID?
        let start: Date
        let calendar: Calendar
    }

    var body: some View {
        let calendar = Calendar.current
        let key = Key(runs: model.stamp(AgentRun.self), start: Planner(calendar: calendar).addingDays(-6, to: model.now),
                      calendar: calendar)
        let runs = model.items(AgentRun.self)
        WidgetProjection(key: key, compute: { ModelUsageSnapshot(runs: runs, start: key.start, calendar: calendar) }) { value in
            if value.buckets.isEmpty {
                let noProfiles = model.items(AgentProfile.self).isEmpty
                Button { model.go(.agents, section: noProfiles ? .connections : .main) } label: {
                    VStack(spacing: 9) {
                        Image(systemName: "chart.bar.xaxis").font(.system(size: 24)).foregroundStyle(.iris)
                        Text("No runs in the last 7 days").font(.system(size: 14, weight: .semibold))
                        Text(noProfiles ? "Choose a model" : "Start a run")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.brand)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                GeometryReader { area in
                    let wide = area.size.width >= 440
                    VStack(alignment: .leading, spacing: 6) {
                        headline(value.totals, wide: wide)
                        ForEach(value.buckets.prefix(3)) { model in
                            bucket(model, total: value.totals.totalTokens, wide: wide)
                        }
                        Spacer(minLength: 0)
                        Button { model.go(.agents, section: .agentUsageModel(nil)) } label: {
                            HStack(spacing: 4) {
                                Text("Last 7 days").foregroundStyle(.mutedInk)
                                Spacer(minLength: 0)
                                Text(value.buckets.count > 3 ? "All \(value.buckets.count) models" : "View usage")
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            }.font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(.brand)
                                .frame(height: 24).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func headline(_ value: AgentUsageTotals, wide: Bool) -> some View {
        let tokens = value.metered > 0 ? value.totalTokens.formatted() : "No reported"
        return Button { model.go(.agents, section: .agentUsage) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value.metered > 0 ? amount(value.totalTokens, wide: wide) : "—")
                    .font(.system(size: 22, weight: .semibold)).tracking(-0.5)
                    .minimumScaleFactor(0.72)
                Text("tokens").foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                InfoTag("\(value.metered)/\(value.runs) runs metered",
                        color: value.metered < value.runs ? .amber : .mutedInk, dense: true)
                    .minimumScaleFactor(0.85)
            }
            .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
            .frame(height: 31).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help("\(tokens) tokens in the last 7 days\n\(value.metered) of \(value.runs) runs reported both input and output")
            .accessibilityLabel("\(tokens) tokens in the last 7 days. \(coverage(value))")
    }

    private func bucket(_ bucket: ModelUsageSnapshot.Bucket, total: Int, wide: Bool) -> some View {
        let value = bucket.totals
        let title = value.metered > 0 ? value.totalTokens.formatted() + " tokens" : "No token data"
        let usage = value.metered > 0 ? amount(value.totalTokens, wide: wide) : "—"
        return Button { model.go(.agents, section: .agentUsageModel(bucket.id)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(bucket.id).fontWeight(.medium)
                    Spacer(minLength: 0)
                    if wide {
                        Text("\(value.metered) of \(value.runs) metered")
                            .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize()
                    }
                    Text(usage).monospacedDigit().fontWeight(.medium)
                        .foregroundStyle(value.metered == 0 ? Color.mutedInk : .ink)
                        .frame(minWidth: wide ? 84 : 30, alignment: .trailing)
                        .fixedSize()
                }.lineLimit(1)
                GeometryReader { geometry in
                    let portion = total > 0 ? Double(value.totalTokens) / Double(total) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.wash)
                        Capsule().fill(Color.iris.opacity(0.8)).frame(width: geometry.size.width * portion)
                    }
                }.frame(height: 6)
            }.frame(height: 39).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help("\(bucket.id)\n\(title)\n\(coverage(value))")
            .accessibilityLabel(bucket.id).accessibilityValue("\(title), \(coverage(value))")
            .accessibilityHint("Inspect runs for this model")
    }

    private func coverage(_ totals: AgentUsageTotals) -> String {
        "\(totals.metered) of \(totals.runs) runs metered"
    }

    private func amount(_ count: Int, wide: Bool) -> String {
        if count < (wide ? 100_000_000 : 100_000) { return count.formatted() }
        return count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }
}
