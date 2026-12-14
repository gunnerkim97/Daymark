import SwiftUI
import DaymarkCore

/// Retain one derived week across minute ticks, hover, and day selection.
/// Only a changed record snapshot, date range or group needs a new projection.
@MainActor
private final class ReviewCache {
    private struct Key: Equatable {
        let through: Date
        let group: ReviewGroup?
        let tasks, sessions, reflections, projects: UUID?
    }
    private var cached: (Key, ReviewData)?
    func read(model: Workspace, through: Date, group: ReviewGroup?) -> ReviewData {
        let tasks = model.enabled(.tasks)
        let focus = model.enabled(.focus)
        let projects = tasks && model.enabled(.projects)
        let key = Key(through: through, group: projects ? group : nil,
                      tasks: tasks ? model.stamp(WorkItem.self) : nil,
                      sessions: focus ? model.stamp(FocusSession.self) : nil,
                      reflections: model.stamp(DailyRecord.self),
                      projects: projects ? model.stamp(Project.self) : nil)
        if let cached, cached.0 == key { return cached.1 }
        let week = ReviewWeek(through: through, tasks: tasks ? model.tasks : [],
                              sessions: focus ? model.items(FocusSession.self) : [],
                              reflections: model.items(DailyRecord.self), group: key.group)
        let data = ReviewData(week: week, projects: projects ? model.projects : [], selected: key.group)
        cached = (key, data)
        return data
    }
}

struct ReviewData {
    let week: ReviewWeek
    let projects: [UUID: Project]
    let selected: ReviewGroup?
    init(week: ReviewWeek, projects: [Project], selected: ReviewGroup?) {
        self.week = week
        self.projects = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        self.selected = selected
    }

    func label(_ group: ReviewGroup) -> (name: String, symbol: String, color: Color) {
        group.label(in: projects)
    }
}

extension ReviewGroup {
    func label(in projects: [UUID: Project]) -> (name: String, symbol: String, color: Color) {
        switch self {
        case .project(let id):
            guard let project = projects[id] else { return ("Missing project", "questionmark.circle", .mutedInk) }
            return (project.name, project.archived ? "archivebox" : "folder.fill", Color.project(project.tint))
        case .unassigned: return ("No project", "tray", .mutedInk)
        case .openFocus: return ("Open focus", "timer", .iris)
        case .missingTask: return ("Removed task", "link", .mutedInk)
        }
    }
}

private enum ReviewSheet: Identifiable {
    case reflection(Date, DailyRecord?)
    case carry([WorkItem])
    case cue(FocusSession)
    var id: String {
        switch self {
        case .reflection: return "reflection"
        case .carry: return "carry"
        case .cue(let row): return row.id.uuidString
        }
    }
}

struct ReviewPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var cache = ReviewCache()
    @State private var metric = ReviewMetric.completed
    @State private var through: Date?
    @State private var selected: Date?
    @State private var group: ReviewGroup?
    @State private var sheet: ReviewSheet?
    @State private var showTime = false
    private let planner = Planner()
    private var today: Date { Calendar.current.startOfDay(for: model.now) }
    private var end: Date { min(through ?? today, today) }
    private var metrics: [ReviewMetric] {
        if !model.enabled(.tasks) { return model.enabled(.focus) ? [.focus] : [.reflections] }
        return model.enabled(.focus) ? [.completed, .focus, .unfinished] : [.completed, .unfinished]
    }

    private var canCompare: Bool { model.enabled(.tasks) && model.enabled(.focus) }
    var body: some View {
        Group {
            if showTime && canCompare {
                TimeEstimatePage(through: $through, group: $group) { day in
                    selected = day
                    showTime = false
                }
            } else {
                standardReview
            }
        }
        .onChange(of: model.location, initial: true) {
            let target = model.selectedDate.map { min(Calendar.current.startOfDay(for: $0), today) }
            showTime = model.location.section == .reviewTime && canCompare
            selected = target
            through = showTime ? target : target.flatMap { $0 < planner.addingDays(-6, to: today) ? $0 : nil }
            metric = model.location.section == .reviewFocus ? .focus : .completed
            group = nil
        }
        .onChange(of: canCompare) { if !canCompare { showTime = false } }
    }

    private var standardReview: some View {
        let data = cache.read(model: model, through: end, group: group)
        let active = metrics.contains(metric) ? metric : (metrics.first ?? .reflections)
        let day = data.week.days.first { $0.day == selected }
        return GeometryReader { geometry in
            ScrollViewReader { proxy in
                PageScroll {
                    VStack(alignment: .leading, spacing: 15) {
                        toolbar(data: data, daily: day != nil).id("review-start")
                        if let selected = data.selected { groupHeader(selected, in: data) }
                        ReviewComparison(report: data.week, metrics: metrics, metric: active, selected: day?.day,
                                         compact: geometry.size.width < 730, pick: { option, prior in
                            metric = option
                            if prior { move(-7) }
                            selected = nil
                        }, choose: select)
                        if let day {
                            daily(day, data: data, metric: active)
                        } else {
                            weekly(data, metric: active, width: geometry.size.width)
                        }
                    }.padding(.bottom, 15).frame(maxWidth: .infinity, alignment: .leading)
                }.onChange(of: selected) { proxy.scrollTo("review-start", anchor: .top) }
                    .onChange(of: group) { proxy.scrollTo("review-start", anchor: .top) }
            }
        }
        .sheet(item: $sheet) { presented in
            Group {
                switch presented {
                case .reflection(let day, let original):
                    ReflectionEditor(day: day, original: original, examples: data.week.days.first { $0.day == day })
                case .carry(let tasks): ReviewCarrySheet(tasks: tasks, now: model.now)
                case .cue(let row): FocusCueEditor(session: row)
                }
            }.environmentObject(model)
        }
    }

    private func toolbar(data: ReviewData, daily: Bool) -> some View {
        ModuleToolbar {
            IconButton("Previous seven days", "chevron.left") { move(-7) }
            Text(range).fontWeight(.medium).monospacedDigit().lineLimit(2)
                .multilineTextAlignment(.center).minimumScaleFactor(0.9).help(range)
            IconButton("Next seven days", "chevron.right") { move(7) }.disabled(end >= today)
            Button("Today") {
                through = nil
                selected = today
                group = nil
            }.help("Review today across all projects")
            Spacer(minLength: 0)
            let totals = data.week.totals
            if !daily && model.enabled(.library) && (totals.completed + totals.unfinished + totals.sessions + totals.reflections > 0) {
                let title = "Draft note…"
                let hint = "Preview a local Library note with the weekly totals, task titles and daily reflections. Session notes stay private."
                ViewThatFits(in: .horizontal) {
                    Button(title, systemImage: "square.and.pencil") {
                        model.modal = .selectedNote(data.note(range: range, metrics: metrics))
                    }.fixedSize().help(hint)
                    IconButton("Draft a weekly note", "square.and.pencil") {
                        model.modal = .selectedNote(data.note(range: range, metrics: metrics))
                    }.help(hint)
                }
            }
            ReviewPeriodPicker(selected: daily ? .day : .week, includeTime: canCompare) { choice in
                if choice == .time {
                    if let selected { through = selected }
                    showTime = true
                } else {
                    selected = choice == .day ? end : nil
                }
            }
        }
    }

    private var range: String {
        let start = planner.addingDays(-6, to: end)
        let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if Calendar.current.isDate(end, equalTo: today, toGranularity: .year),
           Calendar.current.isDate(start, equalTo: today, toGranularity: .year) {
            return start.formatted(format) + " – " + end.formatted(format)
        }
        return start.formatted(format.year()) + " – " + end.formatted(format.year())
    }

    private func move(_ delta: Int) {
        let next = min(today, planner.addingDays(delta, to: end))
        through = next == today ? nil : next
        if let selected { self.selected = min(next, planner.addingDays(delta, to: selected)) }
    }

    private func select(_ day: Date) { selected = day }

    private func groupHeader(_ group: ReviewGroup, in data: ReviewData) -> some View {
        let label = data.label(group)
        return HStack(spacing: 10) {
            Button("All projects", systemImage: "chevron.left") { self.group = nil }
                .buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
            InfoTag(label.name, symbol: label.symbol, color: label.color)
            Spacer()
            if case .project(let id) = group, data.projects[id] != nil {
                Button("Open project", systemImage: "arrow.up.right") {
                    model.go(.projects, id: id, date: selected ?? end)
                }.fixedSize()
            }
        }
    }

    @ViewBuilder private func daily(_ day: ReviewDay, data: ReviewData, metric: ReviewMetric) -> some View {
        ModuleToolbar {
            Text(day.day, format: .dateTime.weekday(.wide).month(.wide).day())
                .font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            if model.enabled(.diary) {
                IconButton("Open this day in Diary", "book.closed") { model.go(.diary, date: day.day) }
            }
            if !day.unfinished.isEmpty {
                Button("Carry forward…", systemImage: "calendar.badge.plus") { sheet = .carry(day.unfinished) }
            }
            if data.selected == nil {
                Button(day.reflection == nil ? "Reflect…" : "Edit reflection…", systemImage: "pencil") {
                    sheet = .reflection(day.day, day.reflection)
                }
            }
        }
        if let record = day.reflection { ReviewReflection(record: record) }
        if day.unfinished.isEmpty && day.completed.isEmpty && day.sessions.isEmpty {
            if day.reflection == nil {
                EmptyPanel("A clear day", symbol: "leaf", message: data.selected != nil
                           ? "Choose All projects to see the rest of this day."
                           : "Use Reflect to save a highlight or a next step.").frame(height: 135)
            }
        } else {
            let order = [metric] + metrics.filter { $0 != metric }
            ForEach(order) { option in
                if option.value(day) > 0 || (option == .focus && !day.sessions.isEmpty) {
                    ReviewEvidence(days: [day], data: data, metric: option, daily: true,
                                   openDay: select, editSession: { sheet = .cue($0) })
                }
            }
        }
    }

    @ViewBuilder private func weekly(_ data: ReviewData, metric: ReviewMetric, width: CGFloat) -> some View {
        let week = data.week
        let hasProjects = model.enabled(.tasks) && model.enabled(.projects) && data.selected == nil && !week.groups.isEmpty
        let hasActivity = week.totals.completed + week.totals.unfinished + week.totals.sessions > 0
        let highlights = week.days.compactMap(\.reflection)
        ModuleToolbar {
            Text("Week in review").font(.system(size: 17, weight: .semibold))
            Spacer(minLength: 0)
            if week.totals.unfinished > 0 {
                Button("Carry forward…", systemImage: "calendar.badge.plus") {
                    sheet = .carry(week.days.flatMap(\.unfinished))
                }.help("Choose unfinished tasks from these seven days and review a new date")
            }
            if data.selected == nil {
                let label = end == today ? "Reflect on today…" : "Reflect on " + end.formatted(.dateTime.month().day()) + "…"
                Button(label, systemImage: "pencil") { sheet = .reflection(end, week.days.last?.reflection) }
                    .help("Reflect on " + end.formatted(.dateTime.month().day()))
            }
        }
        if !hasActivity && highlights.isEmpty {
            EmptyPanel("No activity this week", symbol: "leaf",
                       message: data.selected == nil ? "Choose a day to write a reflection." : "Clear the project filter or check another week.")
                .frame(height: 132)
        } else {
            let sideBySide = width >= 1120 && hasProjects
            let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 15))
            layout {
                if hasProjects || !highlights.isEmpty {
                    VStack(alignment: .leading, spacing: 15) {
                        if hasProjects {
                            ReviewProjects(data: data, metric: metric, metrics: metrics) { id, measure in
                                group = id
                                self.metric = measure
                            }
                        }
                        if !highlights.isEmpty {
                            ReviewHighlights(records: Array(highlights.reversed()), select: select)
                        }
                    }.frame(maxWidth: sideBySide ? width * 0.47 : .infinity)
                }
                if metric != .reflections && hasActivity {
                    ReviewEvidence(days: Array(week.days.reversed()), data: data, metric: metric, daily: false,
                                   openDay: select, editSession: { sheet = .cue($0) })
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
