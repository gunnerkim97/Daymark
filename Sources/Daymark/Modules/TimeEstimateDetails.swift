import SwiftUI
import DaymarkCore

struct TimeEstimateDetails: View {
    @EnvironmentObject private var model: Workspace
    let report: TimeEstimateReport
    let projects: [UUID: Project]
    let group: ReviewGroup?
    @Binding var filter: TimeEstimateFilter
    let width: CGFloat
    let chooseGroup: (ReviewGroup, TimeEstimateFilter) -> Void
    let show: (TimeEstimateSheet) -> Void
    @State private var limit = 24
    @State private var expanded: UUID?

    private var explanation: String {
        switch filter {
        case .compared:
            return "Tasks finished in this period, with all linked time through its last day."
        case .missing:
            return "Completed tasks without recorded time. Their estimates stay out of the comparison."
        case .projects:
            return "The first two columns compare completed tasks. The last shows all work logged in this period."
        case .entries:
            return "Finished work by local end date, including open tasks. Active timers and breaks are excluded."
        }
    }

    var body: some View {
        let total = filter.count(report)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if width >= 580 {
                    Text("Details").font(.system(size: 16, weight: .semibold))
                    Spacer()
                }
                ViewThatFits(in: .horizontal) {
                    controls.pickerStyle(.segmented).fixedSize()
                    controls.pickerStyle(.menu).frame(maxWidth: 270)
                }
            }
            Text(explanation).foregroundStyle(.mutedInk).font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            if total == 0 {
                noRows
            } else if filter == .projects {
                TimeEstimateProjects(report: report, projects: projects, column: column, choose: chooseGroup)
            } else if filter == .entries {
                ForEach(report.entries.prefix(limit)) { entry in
                    if entry.id != report.entries.first?.id { Divider() }
                    TimeEstimateEntry(entry: entry, projects: projects, show: show)
                }
            } else {
                let rows = filter == .compared ? report.compared : report.missing
                HStack(spacing: 8) {
                    Text("Task").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Estimate").foregroundStyle(.tide).frame(width: 69, alignment: .trailing)
                    if filter == .compared {
                        Text("Recorded").foregroundStyle(.iris).frame(width: column, alignment: .trailing)
                        Text("Difference").frame(width: column, alignment: .trailing)
                    } else {
                        Color.clear.frame(width: 100, height: 1)
                    }
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                let maximum = rows.reduce(1) { max($0, $1.recordedSeconds, $1.task.duration * 60) }
                ForEach(rows.prefix(limit)) { row in
                    if row.id != rows.first?.id { Divider() }
                    comparison(row, maximum: maximum)
                    if expanded == row.id {
                        TimeEstimateHistory(row: row, projects: projects, show: show)
                    }
                }
            }
            if total > limit && filter != .projects { Button("Show more") { limit += 30 } }
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).panel()
    }

    private var controls: some View {
        Picker("Time log details", selection: $filter) {
            ForEach(TimeEstimateFilter.allCases) { option in
                if option != .projects || model.enabled(.projects) {
                    Text(option == .projects ? "By project" : "\(option.rawValue) (\(option.count(report)))").tag(option)
                }
            }
        }.labelsHidden()
    }

    @ViewBuilder private var noRows: some View {
        switch filter {
        case .compared:
            Text("No completed tasks have time to compare in this period.")
        case .missing:
            Text(report.totals.completed == 0 ? "No tasks were completed in this period." : "All completed tasks have recorded time.")
        case .projects:
            Text("No project activity for these dates.")
        case .entries:
            Text("No work sessions ended in this period.")
        }
    }

    private var column: CGFloat { width < 670 ? 86 : 116 }

    private func comparison(_ row: TimeEstimate, maximum: Int) -> some View {
        let task = row.task
        let open = expanded == row.id
        let measured = TimeEstimateDisplay.duration(row.recordedSeconds)
        let estimate = Display.minutes(task.duration)
        let value = row.differenceSeconds == nil ? "No recorded time" : measured + " recorded"
        return HStack(spacing: 8) {
            Button { expanded = open ? nil : row.id } label: {
                HStack(spacing: 8) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.mutedInk).frame(width: 13)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: task.title).lineLimit(2).fontWeight(.medium).multilineTextAlignment(.leading)
                        HStack(spacing: 7) {
                            if let date = task.completedAt {
                                Text(date, format: .dateTime.month(.abbreviated).day())
                                    .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize()
                                    .accessibilityLabel("Completed " + date.formatted())
                            }
                            if model.enabled(.projects), group == nil, let id = task.projectID {
                                let label = ReviewGroup.project(id).label(in: projects)
                                InfoTag(label.name, symbol: label.symbol, color: label.color, dense: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if width >= 770, row.differenceSeconds != nil {
                        TimeEstimateBars(estimated: task.duration * 60, recorded: row.recordedSeconds, maximum: maximum)
                            .frame(width: min(165, width * 0.17))
                    }
                    Text(estimate).foregroundStyle(.mutedInk).monospacedDigit().frame(width: 69, alignment: .trailing)
                    if let delta = row.differenceSeconds {
                        Text(measured).monospacedDigit().fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.75)
                            .frame(width: column, alignment: .trailing)
                        Text(TimeEstimateDisplay.difference(delta)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                            .foregroundStyle(delta > 0 ? Color.amber : .mutedInk)
                            .frame(width: column, alignment: .trailing)
                    }
                }.frame(minHeight: 42).contentShape(Rectangle())
            }.buttonStyle(.plain).help(open ? "Hide details for " + task.title : "Show work sessions for " + task.title)
                .accessibilityLabel((open ? "Collapse " : "Expand ") + task.title)
                .accessibilityValue(estimate + " estimated, " + value)
            if row.differenceSeconds == nil {
                Button("Log time…") { show(.log(row.id)) }
                    .frame(width: 100, alignment: .trailing).help("Record work on " + task.title)
            }
        }
    }
}

struct TimeEstimateHistory: View {
    @EnvironmentObject private var model: Workspace
    let row: TimeEstimate
    let projects: [UUID: Project]
    let show: (TimeEstimateSheet) -> Void
    @State private var limit = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TagFlow {
                Button("Open task", systemImage: "arrow.up.right") { model.editTask(row.task) }
                if let minutes = row.draftMinutes {
                    Button("Draft \(Display.minutes(minutes)) task…", systemImage: "square.and.pencil") {
                        var draft = WorkItem(title: "")
                        draft.duration = minutes
                        if let id = row.task.projectID, projects[id]?.archived == false { draft.projectID = id }
                        model.modal = .task(draft, isNew: true)
                    }.help("Start a new task with this recorded time rounded up to whole minutes. Check the estimate before saving.")
                }
                if row.recordedSeconds > 0 {
                    Button("Log time…", systemImage: "plus") { show(.log(row.id)) }
                }
            }
            if row.earlierSeconds > 0 {
                Text(TimeEstimateDisplay.duration(row.earlierSeconds) + " recorded before this period.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
            ForEach(row.sessions.prefix(limit)) { session in
                TimeEstimateEntry(entry: session, projects: projects, nested: true, show: show)
            }
            if row.sessions.count > limit { Button("Show earlier sessions") { limit += 20 } }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13)
            .background(.wash, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct TimeEstimateEntry: View {
    @EnvironmentObject private var model: Workspace
    let entry: FocusSession
    let projects: [UUID: Project]
    var nested = false
    let show: (TimeEstimateSheet) -> Void

    private var range: String {
        let start = entry.startedAt
        let end = entry.endedAt ?? start
        if TimeZone.current.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: end) {
            let format = Date.FormatStyle.dateTime.month().day().hour().minute().timeZone()
            return start.formatted(format) + " – " + end.formatted(format)
        }
        return (min(start, end)..<end).formatted(.interval.month(.abbreviated).day().hour().minute())
    }

    var body: some View {
        let task = entry.taskID.flatMap { model.dependencies.items[$0] }
        let editable = entry.isManual && task != nil
        let title = task?.title ?? entry.title
        HStack(spacing: 10) {
            detailButton(task: task, title: title, editable: editable)
            Menu {
                if let task { Button("Open task", systemImage: "arrow.up.right") { model.editTask(task) } }
                if editable { Button("Correct time…", systemImage: "pencil") { show(.correct(entry)) } }
                Button(entry.cue == nil ? "Add session note…" : "Edit session note…", systemImage: "bookmark") { show(.cue(entry)) }
                Divider()
                Button("Delete session", systemImage: "trash", role: .destructive) { model.removeSession(entry) }
            } label: { Image(systemName: "ellipsis").frame(width: 22, height: 26) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Session actions").accessibilityLabel("Session actions for " + title)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func detailButton(task: WorkItem?, title: String, editable: Bool) -> some View {
        let action = (editable ? "Correct manual entry for " : "Edit session note for ") + title
        let length = TimeEstimateDisplay.duration(entry.accumulated)
        let choice: TimeEstimateSheet = editable ? .correct(entry) : .cue(entry)
        let speaker = range + ", " + length
        return Button { show(choice) } label: {
            HStack(spacing: 10) {
                timing(task: task, title: title)
                if entry.cue != nil { Image(systemName: "bookmark.fill").foregroundStyle(.iris).help("Has a session note") }
                source
                Text(length).fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    .frame(width: 83, alignment: .trailing)
            }.frame(minHeight: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(action)
            .accessibilityLabel(action).accessibilityValue(speaker)
    }

    @ViewBuilder private var source: some View {
        if entry.isManual { InfoTag("Manual", symbol: "pencil", color: .tide, dense: true) }
        else { InfoTag("Timer", symbol: "timer", color: .iris, dense: true) }
    }

    private func timing(task: WorkItem?, title: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !nested { Text(verbatim: title).lineLimit(1).fontWeight(.medium) }
            Text(range).foregroundStyle(.mutedInk).monospacedDigit().font(.system(size: 12))
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if !nested {
                TagFlow {
                    if task == nil, entry.taskID != nil { InfoTag("Removed task", symbol: "link", color: .mutedInk, dense: true) }
                    if let task, !task.isDone { InfoTag("Open task", symbol: "circle", color: .mutedInk, dense: true) }
                    if let id = task?.projectID, model.enabled(.projects) {
                        let label = ReviewGroup.project(id).label(in: projects)
                        InfoTag(label.name, symbol: label.symbol, color: label.color, dense: true)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
