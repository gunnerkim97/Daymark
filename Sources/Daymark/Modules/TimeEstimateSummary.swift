import SwiftUI
import DaymarkCore

enum TimeEstimateDisplay {
    static func duration(_ seconds: Int) -> String {
        guard seconds >= 60 else { return "\(seconds)s" }
        let whole = Display.minutes(seconds / 60)
        return seconds % 60 == 0 ? whole : whole + " \(seconds % 60)s"
    }

    static func difference(_ delta: Int) -> String {
        delta == 0 ? "Even" : (delta > 0 ? "+" : "−") + duration(abs(delta))
    }
}

struct TimeEstimateSummary: View {
    let totals: TimeEstimateTotals
    let compact: Bool
    let select: (TimeEstimateFilter) -> Void

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 24))
        layout {
            comparisons.fixedSize(horizontal: false, vertical: true)
            Divider()
            period.frame(width: compact ? nil : 228, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var comparisons: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Text("Completed tasks").font(.system(size: 16, weight: .semibold))
                if totals.compared > 0 {
                    let delta = totals.recordedSeconds - totals.estimatedSeconds
                    InfoTag(TimeEstimateDisplay.difference(delta) + " vs estimate",
                            color: delta > 0 ? .amber : .mutedInk, dense: true).monospacedDigit()
                        .help("Recorded time minus the estimates for these tasks")
                }
                Spacer()
                Button { select(.compared) } label: {
                    InfoTag("\(totals.compared) of \(totals.completed) with time", symbol: "checkmark.circle", color: .brand)
                }.buttonStyle(.plain).help("Show completed tasks with recorded time")
            }
            if totals.compared == 0 {
                Text(totals.completed > 0
                     ? "Log work on a completed task to compare it with the estimate."
                     : "Choose a period with completed tasks to compare estimates.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 2) {
                    bar("Estimate", totals.estimatedSeconds, color: .tide)
                    bar("Recorded", totals.recordedSeconds, color: .iris)
                }
                let earlier = totals.earlierSeconds > 0
                    ? " Includes " + TimeEstimateDisplay.duration(totals.earlierSeconds) + " from earlier dates." : ""
                Text("Current estimates for tasks with logged time. Tracking may be partial." + earlier)
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bar(_ title: String, _ value: Int, color: Color) -> some View {
        let maxValue = max(1, totals.estimatedSeconds, totals.recordedSeconds)
        let text = TimeEstimateDisplay.duration(value)
        return Button { select(.compared) } label: {
            HStack(spacing: 10) {
                Text(title).foregroundStyle(.mutedInk).frame(width: 65, alignment: .leading)
                GeometryReader { area in
                    Capsule().fill(.wash)
                        .overlay(alignment: .leading) {
                            Capsule().fill(color).frame(width: area.size.width * CGFloat(value) / CGFloat(maxValue))
                        }
                }.frame(height: 9)
                Text(text).fontWeight(.semibold).monospacedDigit().foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(width: 93, alignment: .trailing)
            }.frame(minHeight: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title + " for compared tasks").accessibilityValue("\(value) seconds")
            .help("Show compared tasks with \(text) " + title.lowercased())
    }

    private var period: some View {
        Button { select(.entries) } label: {
            VStack(alignment: .leading, spacing: compact ? 7 : 12) {
                HStack {
                    Text("Logged in period").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk).imageScale(.small)
                }
                let layout = compact ? AnyLayout(HStackLayout(spacing: 15)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                layout {
                    Text(TimeEstimateDisplay.duration(totals.periodSeconds))
                        .font(.system(size: 23, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing: 12) {
                        source("Timer", "timer", totals.timerSeconds)
                        Divider().frame(height: 28)
                        source("Manual", "pencil", totals.manualSeconds)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show all work sessions ending in this period, including unfinished tasks and open focus")
    }

    private func source(_ name: String, _ symbol: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(name, systemImage: symbol).font(.system(size: 12)).foregroundStyle(.mutedInk)
            Text(TimeEstimateDisplay.duration(value)).fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
