import DaymarkCore
import SwiftUI

struct BeforeWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var week = false

    var body: some View {
        if !model.beforeEnabled {
            GlanceRecord("Tasks is off", detail: "Open Settings", symbol: "checklist", color: .mutedInk) {
                model.go(.settings)
            }
        } else {
            BeforeLive { board in
                if board.topics.isEmpty {
                    GlanceRecord("Add a check", detail: "Start with an open task", symbol: "checkmark.shield", color: .beforeInk) {
                        model.go(.before)
                    }
                } else if week {
                    outlook(board.week(from: model.now))
                } else {
                    today(board.today)
                }
            }
        }
    }

    private func openToday() {
        model.go(.before, date: Calendar.current.startOfDay(for: model.now), section: .beforeWeek)
    }

    @ViewBuilder private func today(_ jobs: [BeforeBoard.Job]) -> some View {
        if glance {
            GlanceLabel("Tasks today", value: jobs.count.formatted(), symbol: "checkmark.shield", color: .beforeInk) {
                openToday()
            }
        } else if jobs.isEmpty {
            VStack(spacing: 9) {
                EmptyPanel("No checks today", symbol: "checkmark.shield",
                           message: "Review other open tasks or set a new check.")
                Button("All checks") { model.go(.before) }
            }.frame(height: 180)
        } else {
            GeometryReader { area in
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: openToday) {
                        HStack(spacing: 7) {
                            Text("Tasks today").font(.headline)
                            Spacer(minLength: 4)
                            Text(jobs.count.formatted()).font(.system(size: 23, weight: .semibold, design: .rounded))
                                .foregroundStyle(.beforeInk).monospacedDigit()
                        }.frame(height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Today’s tasks with pending checks")
                    Divider()
                    ForEach(jobs.prefix(3)) { job in
                        Button {
                            model.go(.before, id: job.id, date: Calendar.current.startOfDay(for: model.now), section: .beforeWeek)
                        } label: {
                            HStack(spacing: 9) {
                                let trigger = job.pending.first?.rule.moment
                                Image(systemName: job.sensitive ? "lock" : trigger?.symbol ?? "checkmark.shield")
                                    .foregroundStyle(job.sensitive ? Color.mutedInk : trigger?.tint ?? Color.beforeInk)
                                    .frame(width: 18)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: job.sensitive ? "Private task" : job.task.title)
                                        .fontWeight(.medium).lineLimit(1)
                                    Text(job.sensitive ? "Open to review" : caption(job)).font(.callout)
                                        .foregroundStyle(.mutedInk).lineLimit(1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                if area.size.width >= 420 {
                                    Text(verbatim: job.sensitive ? "" : job.projectName ?? "No project")
                                        .font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                        .frame(width: min(162, area.size.width * 0.27), alignment: .trailing)
                                }
                                Text(job.pending.count.formatted()).fontWeight(.semibold).monospacedDigit()
                                    .foregroundStyle(.beforeInk).frame(width: 31, alignment: .trailing)
                                    .accessibilityLabel("\(job.pending.count) pending checks")
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                    .frame(width: 9).accessibilityHidden(true)
                            }.frame(height: 42).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open checks for this task")
                    }
                }
            }.frame(height: 200)
        }
    }

    private func caption(_ job: BeforeBoard.Job) -> String {
        let moments = Set(job.pending.map(\.rule.moment))
        if moments.count == 2 { return "Focus and Agents" }
        return moments.contains(.agent) ? "Before sending" : "Before Focus"
    }

    @ViewBuilder private func outlook(_ days: [BeforeBoard.Day]) -> some View {
        if glance {
            if let next = days.first(where: { !$0.jobs.isEmpty }) {
                let label = next.date.formatted(.dateTime.weekday(.abbreviated).day())
                GlanceLabel(label + " tasks", value: next.jobs.count.formatted(),
                            symbol: "calendar", color: .beforeInk) {
                    model.go(.before, date: next.date, section: .beforeWeek)
                }
            } else {
                GlanceRecord("No checks this week", detail: "See upcoming days", symbol: "calendar", color: .beforeInk) {
                    model.go(.before, section: .beforeWeek)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Tasks with open checks").font(.headline)
                BeforeWeekChart(days: days, selected: nil, compact: true) { date in
                    model.go(.before, date: date, section: .beforeWeek)
                }
                Text("Planned or due on each day").font(.callout).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(height: 200, alignment: .top)
        }
    }
}

/// All seven days are buttons. Keep a zero label and a true zero bar.
struct BeforeWeekChart: View {
    let days: [BeforeBoard.Day]
    let selected: Date?
    var compact = false
    let choose: (Date) -> Void

    var body: some View {
        let maxCount = max(1, days.map(\.jobs.count).max() ?? 0)
        let height: CGFloat = compact ? 68 : 58
        HStack(spacing: compact ? 3 : 8) {
            ForEach(days) { day in
                let active = selected.map { Calendar.current.isDate($0, inSameDayAs: day.date) } == true
                Button {
                    choose(day.date)
                } label: {
                    VStack(spacing: 4) {
                        Text(day.jobs.count.formatted()).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active ? Color.beforeInk : .ink).lineLimit(1).minimumScaleFactor(0.66)
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4).fill(Color.beforeInk.opacity(0.08))
                            RoundedRectangle(cornerRadius: 4).fill(Color.beforeInk.opacity(active || compact ? 0.92 : 0.55))
                                .frame(height: height * CGFloat(day.jobs.count) / CGFloat(maxCount))
                        }.frame(maxWidth: compact ? 17 : 28).frame(height: height)
                        Text(day.date, format: .dateTime.weekday(compact ? .narrow : .abbreviated))
                            .font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                        Text(day.date, format: .dateTime.day()).fontWeight(active ? .bold : .medium)
                            .foregroundStyle(active ? Color.beforeInk : .ink)
                    }.monospacedDigit().padding(.vertical, compact ? 2 : 8)
                        .frame(maxWidth: .infinity)
                        .background(active ? Color.beforeInk.opacity(0.085) : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(active ? Color.beforeInk : .clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
                    .accessibilityValue("\(day.jobs.count) tasks with pending checks")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help(day.date.formatted(date: .complete, time: .omitted))
            }
        }
    }
}
