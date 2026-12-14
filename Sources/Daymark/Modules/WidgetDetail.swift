import DaymarkCore
import SwiftUI

extension BoardItem {
    var supportsDetail: Bool {
        isPin && (module == .library || module == .projects || module == .research || (module == .tasks && !singleTask))
    }
    var detailSymbol: String {
        switch module {
        case .library: return "link"
        case .tasks: return "checklist"
        case .projects: return "diamond"
        case .research: return "highlighter"
        default: return symbol
        }
    }
    var detailTitle: String {
        switch module {
        case .projects: return "Milestones"
        case .research: return "Highlights"
        case .library: return "Related notes"
        case .tasks: return "More matches"
        default: return module.title
        }
    }
}

/// One live detail view can appear independently or alongside its main view.
struct WidgetDetail: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem
    var glance = false
    @State private var editing: FocusSession?
    @State private var cache = TaskListCache()

    var body: some View {
        Group {
            switch item.module {
            case .focus: focus
            case .habits: habits
            case .goals: goals
            case .forecast: forecast
            case .projects: milestones
            case .research: ResearchHighlights(item: item, glance: glance)
            case .library: notes
            case .tasks: tasks
            default: EmptyView()
            }
        }.frame(maxWidth: .infinity)
            .frame(height: glance ? WidgetSize.glance.bodyHeight : 200, alignment: glance ? .center : .top)
    }

    private func empty(_ message: String, action: String) -> some View {
        VStack(spacing: 10) {
            if !glance {
                Text(message).font(.callout).foregroundStyle(.mutedInk)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Button(action) { item.open(in: model) }.buttonStyle(.plain).foregroundStyle(.brand)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var focus: some View {
        let rows = model.items(FocusSession.self).filter { !$0.active && !$0.isBreak }
            .sorted { $0.startedAt > $1.startedAt }
        return VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                empty("Add a note after a session to remember where to resume.", action: "Open Focus")
            } else {
                DetailRows(items: rows, limit: 4, glance: glance) { session in
                    Button { editing = session } label: {
                        HStack(spacing: 8) {
                            Image(systemName: session.cue == nil ? "bookmark" : "bookmark.fill")
                                .foregroundStyle(.iris).frame(width: 16)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(session.title).fontWeight(.medium)
                                Text(session.cue ?? "Add note").font(.caption).foregroundStyle(.mutedInk)
                            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(session.startedAt, format: .dateTime.month(.abbreviated).day())
                                Text(session.startedAt, format: .dateTime.hour().minute()).font(.caption)
                            }.font(.callout).foregroundStyle(.mutedInk).frame(width: 58, alignment: .trailing)
                            Text(TimeEstimateDisplay.duration(session.accumulated))
                                .font(.callout.weight(.medium)).frame(width: 58, alignment: .trailing)
                        }.monospacedDigit().lineLimit(1).frame(height: 49).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Edit session note for " + session.title)
                }
            }
        }.sheet(item: $editing) { session in FocusCueEditor(session: session) }
    }

    private var habits: some View {
        HabitData(days: 7) { report in
            let rows = report.rows.filter { !$0.paused }
            if rows.isEmpty { empty("Your last seven days of check-ins will appear here.", action: "Open Habits") }
            else {
                VStack(spacing: 7) {
                    DetailRows(items: rows, limit: 3, spacing: 7, glance: glance) { row in
                        VStack(spacing: 5) {
                            Button { model.go(.habits, id: row.id, date: report.today) } label: {
                                HStack {
                                    Text(row.item.title).fontWeight(.medium).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text("\(row.met) of \(row.opportunities) met").font(.callout)
                                        .foregroundStyle(.mutedInk).monospacedDigit().fixedSize()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            HStack(spacing: 4) {
                                ForEach(row.days) { day in
                                    let color = row.item.tint.color
                                    let label = day.id.formatted(.dateTime.weekday(.wide).month().day())
                                    Button { model.go(.habits, id: row.id, date: day.id) } label: {
                                        VStack(spacing: 4) {
                                            Text(day.id, format: .dateTime.weekday(.narrow)).font(.system(size: 11))
                                            Image(systemName: dayIcon(day)).font(.system(size: 11, weight: .medium))
                                        }.frame(maxWidth: .infinity).frame(height: glance ? 33 : 36)
                                            .foregroundStyle(day.state == .met ? color : .mutedInk)
                                            .background(day.state == .met ? color.opacity(0.1) : .wash,
                                                        in: RoundedRectangle(cornerRadius: 6))
                                    }.buttonStyle(.plain).help(label + "\n" + day.total(row.item))
                                        .accessibilityLabel(row.item.title + ", " + label)
                                        .accessibilityValue(day.total(row.item))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func dayIcon(_ day: HabitHistory.Day) -> String {
        switch day.state {
        case .met: return "checkmark"
        case .partial: return "circle.lefthalf.filled"
        case .open, .missed: return "circle"
        case .skipped: return "forward.end"
        default: return "minus"
        }
    }

    private var goals: some View {
        GoalData { values in
            if let progress = values.first(where: { !$0.goal.archived }) {
                Button { model.go(.goals, id: progress.id) } label: {
                    Grid(alignment: .trailing, horizontalSpacing: 5, verticalSpacing: 5) {
                        ForEach(progress.readings.prefix(glance ? 1 : 4)) { reading in
                            let target = reading.target
                            GridRow {
                                HStack(spacing: 5) {
                                    Image(systemName: target.source.symbol).foregroundStyle(target.source.color)
                                        .frame(width: 18)
                                    Text(target.name).lineLimit(1).help(target.name)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                if reading.issue == nil {
                                    Text(reading.current.formatted())
                                    Text("/").foregroundStyle(.mutedInk)
                                    Text(target.target.formatted())
                                    Text(target.label).foregroundStyle(.mutedInk).gridColumnAlignment(.leading)
                                } else {
                                    Text("Unavailable").foregroundStyle(.mutedInk).gridCellColumns(4)
                                }
                            }
                            GridRow {
                                WidgetMeter(fraction: reading.issue == nil ? reading.fraction : 0, color: target.source.color)
                                    .padding(.bottom, 10).gridCellColumns(5).gridCellUnsizedAxes(.horizontal)
                            }
                        }
                    }.font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Review measures for " + progress.goal.title)
            } else { empty("Set a goal to track its measures.", action: "Open Goals") }
        }
    }

    private var forecast: some View {
        ForecastData(count: 7, glance: glance) { report in
            if glance, let best = report.days.max(by: { $0.longest < $1.longest }) {
                let label = best.id.formatted(.dateTime.weekday(.wide))
                GlanceLabel(label, value: Display.minutes(best.longest), symbol: "clock", color: .tide) {
                    model.go(.forecast, date: best.id)
                }
            } else {
                GeometryReader { area in openings(report, wide: area.size.width >= 470) }
            }
        }
    }

    private func openings(_ report: WorkloadForecast, wide: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Day")
                Spacer()
                if wide {
                    Text("Reserved").frame(width: 76, alignment: .trailing)
                    Text("Suggested").frame(width: 76, alignment: .trailing)
                }
                Text("Total open").frame(width: 76, alignment: .trailing)
                Text("Longest").frame(width: 67, alignment: .trailing)
            }.font(.caption.weight(.medium)).foregroundStyle(.mutedInk).frame(height: 22)
            ForEach(report.days) { day in
                Button { model.go(.forecast, date: day.id) } label: {
                    HStack(spacing: 6) {
                        Text(day.id, format: .dateTime.weekday(.abbreviated).day())
                        Spacer(minLength: 0)
                        if wide {
                            Text(Display.minutes(day.committed)).foregroundStyle(.mutedInk)
                                .frame(width: 76, alignment: .trailing)
                            Text(Display.minutes(day.suggested)).foregroundStyle(.mutedInk)
                                .frame(width: 76, alignment: .trailing)
                        }
                        Text(Display.minutes(day.available)).foregroundStyle(.mutedInk)
                            .frame(width: 76, alignment: .trailing)
                        Text(Display.minutes(day.longest)).foregroundStyle(.tide).fontWeight(.medium)
                            .frame(width: 67, alignment: .trailing)
                    }.monospacedDigit().font(.system(size: 12)).lineLimit(1).frame(height: 25).contentShape(Rectangle())
                }.buttonStyle(.plain).help(day.id.formatted(date: .complete, time: .omitted))
            }
        }
    }

    private struct Milestone: Identifiable {
        var id: UUID { entry.id }
        let project: Project
        let entry: RoadmapMilestone
    }

    @ViewBuilder private var milestones: some View {
        let projects = model.projects.filter { !$0.archived && (item.target == nil || $0.id == item.target) }
        let pending = projects.flatMap { project in
            (project.milestones ?? []).filter { !$0.isDone }.map { Milestone(project: project, entry: $0) }
        }.sorted { $0.entry.day < $1.entry.day }
        if pending.isEmpty { empty("Add milestones to the project plan.", action: "Open Projects") }
        else {
            VStack(alignment: .leading, spacing: 0) {
                DetailRows(items: pending, limit: 4, glance: glance) { row in
                    Button { model.go(.projects, id: row.project.id, date: row.entry.day) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "diamond.fill").font(.caption).foregroundStyle(Color.project(row.project.tint))
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.entry.title).fontWeight(.medium)
                                Text(row.project.name).font(.caption).foregroundStyle(.mutedInk)
                            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(RoadmapDate.brief(row.entry.day, relativeTo: model.now))
                                .font(.callout).monospacedDigit().foregroundStyle(.mutedInk).fixedSize()
                        }.frame(height: 49).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(row.entry.title)
                }
            }
        }
    }

    @ViewBuilder private var notes: some View {
        if let target = item.target {
            let links = model.libraryIndex.related(to: target, limit: 8)
            if links.isEmpty { empty("Connect this note to another to follow its links here.", action: "Open note") }
            else {
                VStack(alignment: .leading, spacing: 0) {
                    DetailRows(items: links, limit: 4, glance: false) { link in
                        Button { model.go(.library, id: link.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: link.isSuggestion ? "lightbulb" : "link")
                                    .foregroundStyle(.tide).frame(width: 18)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(link.title).fontWeight(.medium)
                                    Text(link.reason).font(.callout).foregroundStyle(.mutedInk)
                                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(height: 49).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(link.title)
                    }
                }
            }
        }
    }

    @ViewBuilder private var tasks: some View {
        if let id = item.target, let view = model.taskView(id: id) {
            let remaining = cache.read(in: model, scope: .all, view: view).items.dropFirst(4)
            if remaining.isEmpty { empty("All matches fit in the list above.", action: "Open task view") }
            else {
                GeometryReader { area in
                    VStack(spacing: 0) {
                        ForEach(remaining.prefix(5)) { task in
                            TaskLine(task: task, compact: true, showDetails: area.size.width >= 480)
                        }
                    }
                }
            }
        }
    }
}

struct WidgetMeter: View {
    let fraction: Double
    let color: Color
    var body: some View {
        GeometryReader { area in
            Capsule().fill(.wash).overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: area.size.width * min(1, max(0, fraction)))
            }
        }.frame(height: 5).accessibilityHidden(true)
    }
}

private struct ResearchHighlights: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem
    let glance: Bool
    @State private var reading: Passage?

    private struct Passage: Identifiable {
        let questionID: UUID
        let mark: ResearchHighlight
        var id: UUID { mark.id }
    }

    var body: some View {
        let questions = model.items(ResearchQuestion.self).filter { item.target == nil || item.target == $0.id }
        let passages = questions.flatMap { question in
            question.highlights.suffix(6).map { Passage(questionID: question.id, mark: $0) }
        }.sorted { $0.mark.createdAt > $1.mark.createdAt }
        VStack(alignment: .leading, spacing: 6) {
            if passages.isEmpty {
                VStack(spacing: 10) {
                    if !glance {
                        Text("Highlight a passage while reading a source to keep it here.")
                            .font(.callout).foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                    }
                    Button("Open Research") { item.open(in: model) }.buttonStyle(.plain).foregroundStyle(.brand)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            DetailRows(items: passages, limit: 3, spacing: 6, glance: glance) { row in
                Button {
                    if model.item(Note.self, id: row.mark.sourceID) != nil { reading = row }
                    else { model.go(.research, id: row.questionID) }
                } label: {
                    HStack(spacing: 9) {
                        Capsule().fill(.amber.opacity(0.64)).frame(width: 3, height: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.mark.quote).lineLimit(2).multilineTextAlignment(.leading)
                            HStack(spacing: 6) {
                                Text(row.mark.sourceTitle).lineLimit(1).font(.callout).foregroundStyle(.mutedInk)
                                Spacer(minLength: 0)
                                if let page = row.mark.page { InfoTag("Page \(page)", color: .amber, dense: true) }
                            }
                        }
                    }.frame(height: glance ? 55 : 60).contentShape(Rectangle())
                }.buttonStyle(.plain).help(row.mark.quote)
            }
        }.sheet(item: $reading) { row in
            if let source = model.item(Note.self, id: row.mark.sourceID) {
                ResearchReader(questionID: row.questionID, source: source, isSource: true)
            }
        }
    }
}

/// A wider card can expose the next group of records without making the
/// list denser. Keep a single column when all of the records already fit.
private struct DetailRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let limit: Int
    var spacing: CGFloat = 0
    let glance: Bool
    @ViewBuilder var row: (Item) -> Row

    var body: some View {
        if glance {
            if let first = items.first { row(first) }
        } else {
            GeometryReader { area in
                let columns = area.size.width >= 510 && items.count > limit ? 2 : 1
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20), count: columns), spacing: spacing) {
                    ForEach(items.prefix(columns * limit)) { item in row(item) }
                }
            }
        }
    }
}
