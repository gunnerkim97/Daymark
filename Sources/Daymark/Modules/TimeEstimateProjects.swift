import SwiftUI
import DaymarkCore

/// A shared scale lets a person compare across tasks as well as within a
/// single task. The adjacent text columns also work without the chart.
struct TimeEstimateBars: View {
    let estimated: Int
    let recorded: Int
    let maximum: Int
    var body: some View {
        GeometryReader { area in
            let scale = area.size.width / CGFloat(max(1, maximum))
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(.tide).frame(width: CGFloat(estimated) * scale, height: 4)
                Capsule().fill(.iris).frame(width: CGFloat(recorded) * scale, height: 4)
            }
        }.frame(height: 12).accessibilityHidden(true)
    }
}

struct TimeEstimateProjects: View {
    let report: TimeEstimateReport
    let projects: [UUID: Project]
    let column: CGFloat
    let choose: (ReviewGroup, TimeEstimateFilter) -> Void
    @State private var limit = 24

    var body: some View {
        let groups = report.groups.keys.sorted {
            let a = report.groups[$0]?.periodSeconds ?? 0
            let b = report.groups[$1]?.periodSeconds ?? 0
            if a != b { return a > b }
            return $0.label(in: projects).name.localizedStandardCompare($1.label(in: projects).name) == .orderedAscending
        }
        HStack(spacing: 8) {
            Text("Project").frame(maxWidth: .infinity, alignment: .leading)
            Text("Estimate").foregroundStyle(.tide).frame(width: column, alignment: .trailing)
            Text("Recorded").foregroundStyle(.iris).frame(width: column, alignment: .trailing)
            Text("In period").frame(width: column, alignment: .trailing)
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
        ForEach(groups.prefix(limit), id: \.self) { key in
            if key != groups.first { Divider() }
            if let totals = report.groups[key] { row(key, totals: totals) }
        }
        if groups.count > limit { Button("Show more projects") { limit += 24 } }
    }

    private func row(_ key: ReviewGroup, totals: TimeEstimateTotals) -> some View {
        let label = key.label(in: projects)
        let target: TimeEstimateFilter = totals.compared > 0 ? .compared : totals.missing > 0 ? .missing : .entries
        let coverage = totals.completed > 0 ? "\(totals.compared) of \(totals.completed) with time" : "No completed tasks"
        return HStack(spacing: 8) {
            Button { choose(key, target) } label: {
                HStack(spacing: 8) {
                    Image(systemName: label.symbol).foregroundStyle(label.color).frame(width: 18)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: label.name).lineLimit(1).fontWeight(.medium)
                        Text(coverage).font(.system(size: 12)).foregroundStyle(.mutedInk)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    amount(totals.compared > 0 ? totals.estimatedSeconds : nil, color: .mutedInk)
                    amount(totals.compared > 0 ? totals.recordedSeconds : nil, color: .ink)
                }.frame(minHeight: 42).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Review " + label.name)
            Button { choose(key, .entries) } label: {
                amount(totals.periodSeconds, color: .brand).frame(minHeight: 38).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Work logged in " + label.name + " during this period")
                .accessibilityLabel("Entries for " + label.name).accessibilityValue("\(totals.periodSeconds) seconds")
        }
    }

    private func amount(_ seconds: Int?, color: Color) -> some View {
        Text(seconds.map(TimeEstimateDisplay.duration) ?? "—").fontWeight(.medium).monospacedDigit()
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.78).frame(width: column, alignment: .trailing)
    }
}
