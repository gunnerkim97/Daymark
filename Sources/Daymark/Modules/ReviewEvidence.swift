import SwiftUI
import DaymarkCore

struct ReviewProjects: View {
    let data: ReviewData
    let metric: ReviewMetric
    let metrics: [ReviewMetric]
    let open: (ReviewGroup, ReviewMetric) -> Void
    @State private var expanded = false

    private var ordered: [ReviewGroup] {
        data.week.groups.keys.sorted {
            let a = data.week.groups[$0].map(metric.value) ?? 0
            let b = data.week.groups[$1].map(metric.value) ?? 0
            if a != b { return a > b }
            return data.label($0).name.localizedStandardCompare(data.label($1).name) == .orderedAscending
        }
    }

    var body: some View {
        let groups = ordered
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("By project").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                ForEach(metrics) { option in
                    Text(option.rawValue).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(metric == option ? option.color : .mutedInk)
                        .frame(width: 78, alignment: .trailing)
                }
            }
            ForEach(groups.prefix(expanded ? groups.count : 5), id: \.self) { group in
                if let totals = data.week.groups[group] {
                    project(group, totals: totals)
                }
            }
            if groups.count > 5 {
                Button(expanded ? "Show fewer projects" : "Show all \(groups.count) groups") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
        }.panel()
    }

    private func projectValue(_ group: ReviewGroup, name: String, option: ReviewMetric, value: Int) -> some View {
        let color: Color = metric == option ? option.color : .ink
        return Button { open(group, option) } label: {
            Text(option.format(value)).monospacedDigit().font(.system(size: 13, weight: .medium))
                .foregroundStyle(color).frame(width: 78, height: 30, alignment: .trailing).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Review " + option.spoken(value) + " in " + name)
            .accessibilityLabel(name + ", " + option.spoken(value))
    }

    private func project(_ group: ReviewGroup, totals: ReviewTotals) -> some View {
        let label = data.label(group)
        let denominator = max(1, metric.value(data.week.totals))
        let ratio = CGFloat(metric.value(totals)) / CGFloat(denominator)
        let focusOnly = group == .openFocus || group == .missingTask
        let defaultMetric = metrics.first { $0 == metric && metric.value(totals) > 0 } ??
            metrics.first { $0.value(totals) > 0 } ?? .focus
        return HStack(spacing: 8) {
            Button { open(group, defaultMetric) } label: {
                HStack(spacing: 9) {
                    Image(systemName: label.symbol).foregroundStyle(label.color).frame(width: 17)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: label.name).lineLimit(1).fontWeight(.medium)
                        GeometryReader { proxy in
                            Capsule().fill(.wash)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(label.color).frame(width: max(0, proxy.size.width * ratio))
                                }
                        }.frame(height: 4).accessibilityHidden(true)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.mutedInk)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Review " + label.name)
                .accessibilityLabel(label.name).accessibilityValue(metric.spoken(metric.value(totals)))
            ForEach(metrics) { option in
                if focusOnly && option != .focus {
                    Text("—").foregroundStyle(.mutedInk).frame(width: 78, alignment: .trailing).accessibilityHidden(true)
                } else {
                    projectValue(group, name: label.name, option: option, value: option.value(totals))
                }
            }
        }
    }
}

struct ReviewEvidence: View {
    let days: [ReviewDay]
    let data: ReviewData
    let metric: ReviewMetric
    let daily: Bool
    let openDay: (Date) -> Void
    let editSession: (FocusSession) -> Void
    @State private var limit = 20

    private var title: String {
        switch metric {
        case .completed: return "Completed tasks"
        case .focus: return "Finished sessions"
        case .unfinished: return "Unfinished tasks"
        case .reflections: return "Reflections"
        }
    }
    private var explanation: String {
        switch metric {
        case .completed: return "A task appears on the day you check it off."
        case .focus: return "Finished work sessions appear on the day they end."
        case .unfinished: return "No open tasks are planned for these dates."
        case .reflections: return "Select a day to write a reflection."
        }
    }

    var body: some View {
        let total = daily ? ReviewTotals(days) : data.week.totals
        let count = metric == .focus ? total.sessions : metric.value(total)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 15, weight: .semibold))
                InfoTag(count.formatted(), color: metric.color, dense: true)
                Spacer()
                if metric == .unfinished && count > 0 {
                    Text(Display.minutes(total.estimatedMinutes) + " estimated").foregroundStyle(.mutedInk).monospacedDigit()
                } else if metric == .focus && count > 0 {
                    Label(Display.minutes(total.minutes), systemImage: "timer").foregroundStyle(.iris).monospacedDigit()
                        .help(metric.definition)
                }
            }
            if count == 0 {
                Text(explanation).foregroundStyle(.mutedInk)
            } else if metric == .focus && days.contains(where: { $0.sessions.contains { !$0.accumulated.isMultiple(of: 60) } }) {
                Text("Totals combine session seconds before counting whole minutes for each day.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(days) { day in
                let rows = metric == .unfinished ? day.unfinished : day.completed
                let size = metric == .focus ? day.sessions.count : rows.count
                if size > 0 {
                    VStack(alignment: .leading, spacing: 5) {
                        if !daily { dayLink(day) }
                        if metric == .focus {
                            ForEach(day.sessions.prefix(limit)) { session in
                                ReviewSessionLine(session: session) { editSession(session) }
                            }
                        } else {
                            ForEach(rows.prefix(limit)) { task in
                                ReviewTaskLine(task: task, data: data)
                            }
                        }
                        if size > limit {
                            Button("Show more for " + day.day.formatted(.dateTime.month().day())) { limit += 30 }
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func dayLink(_ day: ReviewDay) -> some View {
        Button { openDay(day.day) } label: {
            HStack(spacing: 6) {
                Text(day.day, format: .dateTime.weekday(.wide).month(.wide).day())
                Image(systemName: "arrow.up.right").imageScale(.small)
                Spacer()
                Text(metric.format(metric.value(day))).monospacedDigit()
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                .padding(.top, 5).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Review this day")
            .accessibilityLabel("Review " + day.day.formatted(.dateTime.weekday(.wide).month().day()))
            .accessibilityValue(metric.spoken(metric.value(day)))
    }
}

private struct ReviewTaskLine: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    let data: ReviewData
    var body: some View {
        HStack(spacing: 8) {
            TaskCheck(task: task)
            Button { model.editTask(task) } label: {
                HStack(spacing: 9) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: task.title).lineLimit(2).multilineTextAlignment(.leading)
                        if !task.isDone && (!task.steps.isEmpty || !task.waitsFor.isEmpty) {
                            HStack(spacing: 6) {
                                if !task.steps.isEmpty {
                                    InfoTag("\(task.steps.filter(\.isDone).count)/\(task.steps.count)", symbol: "checklist", color: .mutedInk, dense: true)
                                }
                                if !task.waitsFor.isEmpty && model.dependencies.blocked(task) {
                                    InfoTag("Waiting", symbol: "link", color: .amber, dense: true)
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !task.isDone, let due = task.deadline {
                        InfoTag("Due " + due.formatted(.dateTime.month().day()), symbol: "flag.fill",
                                color: due < Calendar.current.startOfDay(for: model.now) ? .coral : .amber, dense: true)
                    } else if data.selected == nil, let id = task.projectID, let project = data.projects[id] {
                        InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                            .frame(maxWidth: 118, alignment: .leading)
                    }
                    Group {
                        if let date = task.completedAt {
                            Text(date, style: .time).accessibilityLabel("Completed at " + date.formatted(.dateTime.hour().minute()))
                        } else {
                            Text(Display.minutes(task.duration)).accessibilityLabel("\(task.duration) minutes estimated")
                        }
                    }.font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
                        .foregroundStyle(.mutedInk).frame(width: 77, alignment: .trailing)
                }.frame(minHeight: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Edit " + task.title)
        }
    }
}

private struct ReviewSessionLine: View {
    @EnvironmentObject private var model: Workspace
    let session: FocusSession
    let edit: () -> Void
    var body: some View {
        let minutes = session.accumulated / 60
        let seconds = session.accumulated % 60
        let duration = minutes == 0 ? "\(seconds)s" : seconds == 0 ? Display.minutes(minutes) : "\(minutes)m \(seconds)s"
        let full = session.accumulated == session.targetSeconds
        HStack(spacing: 8) {
            Button(action: edit) {
                HStack(spacing: 9) {
                    Image(systemName: session.cue == nil ? (session.isManual ? "clock" : "timer") : "bookmark.fill").foregroundStyle(.iris).frame(width: 21)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: session.title).fontWeight(.medium).lineLimit(1)
                        if let cue = session.cue { Text(verbatim: cue).foregroundStyle(.mutedInk).lineLimit(2) }
                    }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    if session.isManual { InfoTag("Manual", symbol: "pencil", color: .tide, dense: true) }
                    if !full { InfoTag("Ended early", color: .amber, dense: true) }
                    if let end = session.endedAt {
                        Text(end, style: .time).font(.system(size: 12)).foregroundStyle(.mutedInk).monospacedDigit()
                            .accessibilityLabel("Ended at " + end.formatted(.dateTime.hour().minute()))
                    }
                    Text(duration).lineLimit(1).minimumScaleFactor(0.8).monospacedDigit().foregroundStyle(.iris)
                        .frame(width: 70, alignment: .trailing)
                        .accessibilityLabel("\(session.accumulated) seconds of \(session.targetSeconds)")
                }.frame(minHeight: 31).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Edit session note\n\(duration) of \(Display.minutes(session.targetSeconds / 60))")
            if model.enabled(.tasks), let id = session.taskID, let task = model.dependencies.items[id] {
                IconButton("Open task “\(task.title)”", "arrow.up.right") { model.editTask(task) }
            }
        }
    }
}
