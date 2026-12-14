import SwiftUI
import DaymarkCore

struct ReviewPeriodPicker: View {
    enum Period { case week, day, time }
    let selected: Period
    var includeTime = true
    let select: (Period) -> Void

    var body: some View {
        Picker("Review period", selection: Binding(get: { selected }, set: select)) {
            Text("Week").tag(Period.week)
            Text("Day").tag(Period.day)
            if includeTime { Text("Time log").tag(Period.time) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
    }
}

enum TimeEstimateFilter: String, CaseIterable, Identifiable {
    case compared = "Compared"
    case missing = "No time"
    case projects = "Projects"
    case entries = "Entries"
    var id: Self { self }
    func count(_ report: TimeEstimateReport) -> Int {
        switch self {
        case .compared: return report.totals.compared
        case .missing: return report.totals.missing
        case .projects: return report.groups.count
        case .entries: return report.totals.entries
        }
    }
}

enum TimeEstimateSheet: Identifiable {
    case log(UUID?)
    case correct(FocusSession)
    case cue(FocusSession)
    var id: String {
        switch self {
        case .log: return "add"
        case .correct(let row): return "edit" + row.id.uuidString
        case .cue(let row): return "cue" + row.id.uuidString
        }
    }
}

private struct TimeEstimateData {
    let report: TimeEstimateReport
    let projects: [UUID: Project]
    let orderedGroups: [ReviewGroup]
    let current: ReviewGroup?
}

@MainActor
private final class TimeEstimateCache {
    private struct Key: Equatable {
        let through: Date
        let days: Int
        let group: ReviewGroup?
        let zone: TimeZone
        let tasks, sessions, projects: UUID?
    }
    private var cached: (Key, TimeEstimateData)?

    func read(_ model: Workspace, end: Date, days: Int, group: ReviewGroup?) -> TimeEstimateData {
        let enabled = model.enabled(.projects)
        let key = Key(through: end, days: days, group: enabled ? group : nil, zone: .current,
                      tasks: model.stamp(WorkItem.self), sessions: model.stamp(FocusSession.self),
                      projects: enabled ? model.stamp(Project.self) : nil)
        if let cached, cached.0 == key { return cached.1 }
        let report = TimeEstimateReport(through: end, days: days, tasks: model.tasks,
                                        sessions: model.items(FocusSession.self), group: key.group)
        let projects = Dictionary(uniqueKeysWithValues: (enabled ? model.projects : []).map { ($0.id, $0) })
        var groups = Set(report.groups.keys)
        if let current = key.group { groups.insert(current) }
        let ordered = groups.sorted { $0.label(in: projects).name.localizedStandardCompare($1.label(in: projects).name) == .orderedAscending }
        let result = TimeEstimateData(report: report, projects: projects, orderedGroups: ordered, current: key.group)
        cached = (key, result)
        return result
    }
}

struct TimeEstimatePage: View {
    @EnvironmentObject private var model: Workspace
    @Binding var through: Date?
    @Binding var group: ReviewGroup?
    let leave: (Date?) -> Void
    @State private var cache = TimeEstimateCache()
    @State private var days = 7
    @State private var selected: TimeEstimateFilter?
    @State private var sheet: TimeEstimateSheet?
    private var today: Date { Calendar.current.startOfDay(for: model.now) }
    private var end: Date { min(today, Calendar.current.startOfDay(for: through ?? today)) }

    var body: some View {
        let data = cache.read(model, end: end, days: days, group: group)
        let totals = data.report.totals
        let enabled = model.enabled(.projects)
        let choice = selected == .projects && !enabled ? nil : selected
        let filter = choice ?? (totals.compared > 0 ? .compared : totals.missing > 0 ? .missing : .entries)
        GeometryReader { area in
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    dates(data.report)
                    controls(data)
                    if totals.completed == 0 && totals.entries == 0 {
                        empty
                    } else {
                        TimeEstimateSummary(totals: totals, compact: area.size.width < 760) { selected = $0 }
                        TimeEstimateDetails(report: data.report, projects: data.projects, group: data.current,
                                            filter: Binding(get: { filter }, set: { choice in
                                                if choice == .projects { group = nil }
                                                selected = choice
                                            }), width: area.size.width, chooseGroup: { key, view in
                                                group = key
                                                selected = view
                                            }) { sheet = $0 }
                            .id(filter)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 15)
            }
        }
        .sheet(item: $sheet) { choice in
            Group {
                switch choice {
                case .log(let id):
                    TimeEstimateEditor(taskID: id, end: proposedEnd, saved: reveal)
                case .correct(let row):
                    TimeEstimateEditor(taskID: row.taskID, end: row.endedAt ?? proposedEnd, original: row, saved: reveal)
                case .cue(let row):
                    FocusCueEditor(session: row)
                }
            }.environmentObject(model)
        }
        .onChange(of: model.enabled(.projects)) { if !model.enabled(.projects) { group = nil } }
    }

    private func dates(_ report: TimeEstimateReport) -> some View {
        let range = (report.start..<report.through).formatted(.interval.year().month(.abbreviated).day())
        return ModuleToolbar {
            IconButton("Previous \(days) days", "chevron.left") { move(-days) }
            Text(range).fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75).help(range)
            IconButton("Next \(days) days", "chevron.right") { move(days) }.disabled(end >= today)
            Button("Today") { through = nil }.help("End this period today")
            Spacer(minLength: 0)
            ReviewPeriodPicker(selected: .time) { leave($0 == .day ? end : nil) }
        }
    }

    private func controls(_ data: TimeEstimateData) -> some View {
        ModuleToolbar {
            Picker("Time log range", selection: $days) {
                ForEach([7, 30, 90], id: \.self) { Text("\($0) days").tag($0) }
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
            if model.enabled(.projects), !data.orderedGroups.isEmpty {
                Picker("Project", selection: Binding(get: { data.current }, set: { key in
                    group = key
                    selected = nil
                })) {
                    Text("All projects").tag(nil as ReviewGroup?)
                    ForEach(data.orderedGroups, id: \.self) { key in
                        let label = key.label(in: data.projects)
                        Label(label.name, systemImage: label.symbol).tag(Optional(key))
                    }
                }.labelsHidden().frame(maxWidth: 210).help(data.current?.label(in: data.projects).name ?? "All projects")
            }
            Spacer(minLength: 0)
            if !model.tasks.isEmpty {
                Button("Log time…", systemImage: "plus") { sheet = .log(nil) }
                    .fixedSize().buttonStyle(.borderedProminent)
                    .help("Record completed work on a task without starting the timer")
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            EmptyPanel("No work logged for these dates", symbol: "clock",
                       message: emptyMessage)
            if group != nil {
                Button("All projects") { group = nil }
            } else {
                Button("Open Focus", systemImage: "timer") { model.go(.focus) }
            }
        }.frame(maxWidth: .infinity, minHeight: 200).panel()
    }

    private var emptyMessage: String {
        if group != nil { return "Choose another project or date range to see completed tasks and work sessions." }
        if model.tasks.isEmpty { return "Start a focus timer or create a task to record work by hand." }
        return "Choose Log time for work you did without a timer. Complete a task to compare its estimate."
    }

    private var proposedEnd: Date {
        if end == today { return model.now }
        return Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: end) ?? end
    }

    private func reveal(_ session: FocusSession) {
        guard let instant = session.endedAt else { return }
        let day = Calendar.current.startOfDay(for: instant)
        if day < Planner().addingDays(1 - days, to: end) || day > end { through = day }
        if let group, let id = session.taskID, let task = model.item(WorkItem.self, id: id),
           group != (task.projectID.map(ReviewGroup.project) ?? .unassigned) { self.group = nil }
        selected = .entries
    }

    private func move(_ delta: Int) {
        let next = min(today, Planner().addingDays(delta, to: end))
        through = next == today ? nil : next
    }
}
