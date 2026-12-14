import SwiftUI
import DaymarkCore

private extension RoadmapSummary {
    var color: Color { .project(project.tint) }
}

/// Which project has a date to look at next?
struct ProjectsWidget: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        let rows = RoadmapSummary.make(projects: model.projects, tasks: model.tasks, now: model.now)
        let targets = rows.map(ProjectTarget.init).sorted(by: ProjectTarget.earliest).prefix(3)
        GeometryReader { geometry in
            if targets.isEmpty {
                VStack(spacing: 12) {
                    EmptyPanel("No active projects", symbol: "folder",
                               message: "Create a project to track its milestones and deadlines.")
                    Button("Open Projects") { model.go(.projects) }
                }.frame(height: 175)
            } else if geometry.size.width >= 740 {
                HStack(spacing: 12) {
                    ForEach(targets) { target in
                        ProjectWidgetTile(target: target, single: targets.count == 1)
                    }
                }
            } else {
                let maximum = targets.lazy.map { $0.row.count }.max() ?? 0
                let countWidth = RoadmapCompletion.columnWidth(for: maximum)
                VStack(spacing: 0) {
                    ForEach(targets) { target in
                        if target.id != targets.first?.id { Divider() }
                        ProjectWidgetRow(target: target, count: targets.count, countWidth: countWidth)
                    }
                }
            }
        }
    }
}

private struct ProjectTarget: Identifiable {
    let row: RoadmapSummary
    let entry: RoadmapEntry?
    var id: UUID { row.id }

    init(_ row: RoadmapSummary) {
        self.row = row
        entry = row.next
    }

    static func earliest(_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.entry?.date ?? .distantFuture) < (rhs.entry?.date ?? .distantFuture)
    }

    var kind: (label: String, symbol: String, color: Color) {
        switch entry {
        case .milestone: return ("Milestone", "diamond.fill", .iris)
        case .deadline: return ("Deadline", "flag.fill", .amber)
        case .task: return ("Planned", "calendar", row.color)
        case nil: return ("No upcoming dates", "calendar", .mutedInk)
        }
    }

    var pending: String {
        if row.unscheduled > 0 { return "\(Display.minutes(row.unscheduledMinutes)) unscheduled" }
        return row.remainingMinutes == 0 ? "No open tasks" : "All tasks scheduled"
    }

    var completion: String {
        row.count == 0 ? "No tasks" : "\(row.completed)/\(row.count) done"
    }

    var date: some View {
        Group {
            if let day = entry?.date {
                InfoTag(RoadmapDate.brief(day, relativeTo: row.today), color: day < row.today ? .coral : row.color, dense: true)
                    .fixedSize().accessibilityLabel(day.formatted(date: .complete, time: .omitted))
            }
        }
    }
}

private struct ProjectWidgetTile: View {
    @EnvironmentObject private var model: Workspace
    @State private var hover = false
    let target: ProjectTarget
    let single: Bool
    private var row: RoadmapSummary { target.row }

    var body: some View {
        Button { model.go(.projects, id: row.id, date: target.entry?.date) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Image(systemName: "folder.fill").foregroundStyle(row.color)
                    Text(row.project.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.callout.weight(.semibold)).foregroundStyle(row.color)
                }
                if single {
                    HStack(spacing: 20) {
                        progress.frame(maxWidth: 175, alignment: .leading)
                        Divider()
                        VStack(alignment: .leading, spacing: 9) {
                            Text("Remaining work").font(.callout.weight(.semibold)).foregroundStyle(.mutedInk)
                            InfoTag("\(Display.minutes(row.remainingMinutes - row.unscheduledMinutes)) planned", symbol: "calendar", color: row.color)
                            InfoTag("\(Display.minutes(row.unscheduledMinutes)) unscheduled", symbol: "tray",
                                    color: row.unscheduled == 0 ? .mutedInk : .amber)
                        }
                        Divider()
                        singleDates
                    }
                } else {
                    Spacer(minLength: 0)
                    progress
                    Divider()
                    next.frame(height: 57, alignment: .topLeading)
                    Spacer(minLength: 0)
                }
            }
            .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(row.color.opacity(hover ? 0.12 : 0.065), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.help("Open \(row.project.name)")
    }

    private var progress: some View {
        HStack(spacing: 10) {
            if row.count > 0 {
                ZStack {
                    Circle().stroke(row.color.opacity(0.17), lineWidth: 5)
                    Circle().trim(from: 0, to: CGFloat(row.completed) / CGFloat(row.count))
                        .stroke(row.color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if row.completed == row.count {
                        Image(systemName: "checkmark").font(.callout.bold()).foregroundStyle(row.color)
                    } else {
                        Text("\(min(99, Int((Double(row.completed) * 100 / Double(row.count)).rounded())))%")
                            .font(.system(size: 10.5, weight: .bold)).monospacedDigit().foregroundStyle(row.color)
                    }
                }.frame(width: 36, height: 36).padding(3).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(target.completion).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                if row.count == 0 {
                    Text("No estimates yet").foregroundStyle(.mutedInk).font(.callout)
                } else {
                    Text("\(Display.minutes(row.remainingMinutes)) remaining")
                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
            }.lineLimit(1)
        }
    }

    @ViewBuilder private var singleDates: some View {
        let entries = row.keyDates
        if entries.isEmpty {
            next
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Key dates").font(.callout.weight(.semibold)).foregroundStyle(.mutedInk)
                ForEach(entries.prefix(3)) { entry in
                    HStack(spacing: 8) {
                        if case .milestone = entry {
                            Image(systemName: "diamond.fill").foregroundStyle(.iris).accessibilityLabel("Milestone")
                        } else {
                            Image(systemName: "flag.fill").foregroundStyle(.amber).accessibilityLabel("Deadline")
                        }
                        Text(entry.title).lineLimit(1).fontWeight(.medium)
                        Spacer(minLength: 0)
                        if let day = entry.date {
                            InfoTag(RoadmapDate.brief(day, relativeTo: row.today), color: day < row.today ? .coral : row.color, dense: true)
                                .fixedSize()
                        }
                    }
                }
            }
        }
    }

    private var next: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Label(target.kind.label, systemImage: target.kind.symbol)
                    .foregroundStyle(target.kind.color).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
                target.date
            }
            Text(target.entry?.title ?? target.pending)
                .font(.system(size: 13, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ProjectWidgetRow: View {
    @EnvironmentObject private var model: Workspace
    let target: ProjectTarget
    let count: Int
    let countWidth: CGFloat
    private var row: RoadmapSummary { target.row }

    var body: some View {
        Button { model.go(.projects, id: row.id, date: target.entry?.date) } label: {
            VStack(alignment: .leading, spacing: count == 3 ? 6 : 10) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill").font(.caption).foregroundStyle(row.color)
                    Text(row.project.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    if row.count > 0 {
                        RoadmapCompletion(completed: row.completed, total: row.count, countWidth: countWidth)
                    } else {
                        Text("No tasks").font(.system(size: 11.5)).foregroundStyle(.mutedInk).fixedSize()
                    }
                }
                if count < 3 && row.count > 0 { RoadmapProgress(row: row) }
                if let entry = target.entry {
                    HStack(spacing: 6) {
                        Image(systemName: target.kind.symbol).foregroundStyle(target.kind.color).accessibilityLabel(target.kind.label)
                        Text(entry.title).lineLimit(count == 1 ? 2 : 1).foregroundStyle(.mutedInk)
                        Spacer(minLength: 3)
                        target.date
                    }.font(.system(size: 12))
                } else {
                    Text(count == 1 ? target.kind.label : target.pending).font(.callout).foregroundStyle(.mutedInk)
                }
                if count == 1 {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Remaining work", systemImage: "clock").font(.callout)
                        Text(Display.minutes(row.remainingMinutes)).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                        InfoTag(target.pending, symbol: "tray", color: row.unscheduled == 0 ? .mutedInk : .amber)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        .background(row.color.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .frame(maxWidth: .infinity, minHeight: count == 1 ? 192 : count == 2 ? 96 : 64, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open \(row.project.name)")
    }
}

/// Give the completed and total values separate trailing edges. Use the
/// largest project on this surface so a one-digit total can't shift a row.
struct RoadmapCompletion: View {
    let completed: Int
    let total: Int
    let countWidth: CGFloat

    static func columnWidth(for maximum: Int) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        return min(34, ceil((String(maximum) as NSString).size(withAttributes: [.font: font]).width) + 1)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(String(completed)).frame(width: countWidth, alignment: .trailing)
            Text("/")
            Text(String(total)).frame(width: countWidth, alignment: .trailing)
            Text("done").padding(.leading, 2)
        }.font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.mutedInk)
            .lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(completed) of \(total) tasks completed")
    }
}

struct RoadmapProgress: View {
    let color: Color
    let fraction: CGFloat
    init(row: RoadmapProject) {
        color = row.color
        fraction = CGFloat(row.completed.count) / CGFloat(max(1, row.tasks.count))
    }
    init(row: RoadmapSummary) {
        color = row.color
        fraction = CGFloat(row.completed) / CGFloat(max(1, row.count))
    }
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(color.opacity(0.14))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: proxy.size.width * fraction)
                }
        }.frame(height: 5).accessibilityHidden(true)
    }
}
