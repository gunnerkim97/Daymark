import DaymarkCore
import SwiftUI

/// Use the same seven-day comparison as the Time log. A task with no linked
/// work has unknown duration and must not lower the recorded bar.
struct EstimateWidget: View {
    @EnvironmentObject private var model: Workspace
    private struct Key: Equatable {
        let tasks: UUID?
        let sessions: UUID?
        let calendar: Calendar
        let through: Date
    }

    var body: some View {
        if model.enabled(.tasks) && model.enabled(.focus) {
            let calendar = Calendar.current
            let tasks = model.tasks
            let sessions = model.items(FocusSession.self)
            let key = Key(tasks: model.stamp(WorkItem.self), sessions: model.stamp(FocusSession.self),
                          calendar: calendar, through: calendar.startOfDay(for: model.now))
            WidgetProjection(key: key, compute: {
                TimeEstimateReport(through: key.through, tasks: tasks, sessions: sessions, calendar: calendar).totals
            }) { totals in
                Button { model.go(.review, date: key.through, section: .reviewTime) } label: {
                    if totals.compared > 0 {
                        comparison(totals)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "timer").font(.system(size: 24)).foregroundStyle(.good)
                            Text("No recent comparisons").font(.system(size: 14, weight: .semibold))
                            Text("Log work on a finished task to compare it with the estimate.")
                                .font(.system(size: 13)).foregroundStyle(.mutedInk).frame(maxWidth: 245)
                            Text("Open time log").font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                        }.multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                }.buttonStyle(.plain)
                    .help("Compare the last seven days in Review\nWork may be only partially recorded.")
                    .accessibilityHint("Compare completed tasks in the time log")
            }
        }
    }

    private func comparison(_ totals: TimeEstimateTotals) -> some View {
        let scale = max(1, totals.estimatedSeconds, totals.recordedSeconds)
        let delta = totals.recordedSeconds - totals.estimatedSeconds
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("Last 7 days").font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                InfoTag("\(totals.compared)/\(totals.completed) tasks logged", color: .mutedInk, dense: true)
                    .accessibilityLabel("\(totals.compared) of \(totals.completed) completed tasks with time")
            }
            Spacer(minLength: 0)
            bar("Estimated", value: totals.estimatedSeconds, scale: scale, color: .tide)
            Spacer(minLength: 0)
            bar("Recorded", value: totals.recordedSeconds, scale: scale, color: .iris)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                InfoTag(TimeEstimateDisplay.difference(delta) + " vs estimate", color: delta > 0 ? .amber : .mutedInk, dense: true)
                Spacer(minLength: 0)
                Text("Time log").foregroundStyle(.brand)
                Image(systemName: "chevron.right").foregroundStyle(.brand).font(.caption.weight(.semibold))
            }.font(.system(size: 12, weight: .medium)).frame(height: 24)
        }.lineLimit(1).monospacedDigit().contentShape(Rectangle())
    }

    private func bar(_ title: String, value: Int, scale: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                Text(TimeEstimateDisplay.duration(value)).font(.system(size: 20, weight: .semibold))
                    .minimumScaleFactor(0.75)
            }
            GeometryReader { area in
                Capsule().fill(.wash)
                    .overlay(alignment: .leading) {
                        Capsule().fill(color).frame(width: area.size.width * CGFloat(value) / CGFloat(scale))
                    }
            }.frame(height: 9)
        }
    }
}
