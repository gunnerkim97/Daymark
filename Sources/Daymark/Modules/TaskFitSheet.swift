import SwiftUI
import DaymarkCore

/// A single free opening and a short list of alternatives. A row is a proposal,
/// never an implicit write when the date, project or time limit changes.
struct TaskFitSheet: View {
    @EnvironmentObject private var model: Workspace
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.end) private var end = 1020
    @AppStorage(PlannerPreference.gap) private var gap = 0
    @State private var day: Date
    @State private var projectID: UUID?
    @State private var maximum: Int?
    @State private var shortest = false
    @State private var inbox = true
    @State private var endingAt: Int?
    @State private var issue: String?
    private let planner = Planner()

    init(day: Date, projectID: UUID? = nil, endingAt: Int? = nil) {
        _endingAt = State(initialValue: endingAt)
        _day = State(initialValue: Calendar.current.startOfDay(for: day))
        _projectID = State(initialValue: projectID)
    }

    private var hours: Range<Int> { PlannerPreference.hours(start: start, end: end) }
    private var settings: TaskFit.Options {
        .init(request: .init(day: day, now: model.now, start: hours.lowerBound, end: hours.upperBound, gap: gap,
                             includeBacklog: inbox, excluded: Set(model.items(ReturnWindow.self).flatMap(\.taskIDs)),
                             workHours: model.weeklyHours),
              maximum: maximum, projectID: projectID, endingAt: endingAt, shortestFirst: shortest)
    }

    var body: some View {
        let options = settings
        let ready = model.calendarConnection.ready(for: day)
        let result = Result<TaskFit.Report?, Error> {
            guard ready else { return nil }
            return try TaskFit.preview(tasks: model.planningTasks, projects: model.projects, options: options)
        }
        let count = (try? result.get())?.suggestions.count ?? 0
        let panelHeight: CGFloat = count == 1 ? 372 : count == 2 ? 445 : count == 0 ? 423 : 514
        VStack(alignment: .leading, spacing: 13) {
            header
            switch result {
            case .success(.some(let report)): content(report, options: options)
            case .success(nil): status("Check calendar availability", detail: model.calendarConnection.status)
            case .failure(let error): status("Check your filters", detail: error.localizedDescription)
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.coral)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("Open Planner", systemImage: "calendar") {
                    model.modal = nil
                    model.go(.planner, date: day)
                }.buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                Button("Done") { model.modal = nil }.keyboardShortcut(.cancelAction)
            }
        }.padding(21).frame(width: 576, height: issue == nil ? panelHeight : 514).foregroundStyle(.ink)
            .onChange(of: day, initial: true) { previous, current in
                model.calendarConnection.load(around: current)
                issue = nil
                if previous != current { endingAt = nil }
            }
            .onChange(of: projectID) { _, _ in issue = nil }
            .onChange(of: maximum) { _, _ in issue = nil }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "clock.badge.checkmark").font(.system(size: 18)).foregroundStyle(.tide)
            Text("What fits?").font(.system(size: 19, weight: .semibold)).tracking(-0.3)
            Spacer()
            Button("Today") { day = planner.calendar.startOfDay(for: model.now) }
                .disabled(planner.calendar.isDate(day, inSameDayAs: model.now))
            IconButton("Previous day", "chevron.left") { day = planner.addingDays(-1, to: day) }
                .disabled(day <= planner.calendar.startOfDay(for: model.now))
            DatePicker("Date", selection: $day, in: planner.calendar.startOfDay(for: model.now)..., displayedComponents: .date)
                .labelsHidden().fixedSize()
            IconButton("Next day", "chevron.right") { day = planner.addingDays(1, to: day) }
        }
    }

    @ViewBuilder private func content(_ report: TaskFit.Report, options: TaskFit.Options) -> some View {
        if let slot = report.selected {
            FitOpenings(report: report, selected: slot) { id in endingAt = id; issue = nil }
            filters
            if report.suggestions.isEmpty {
                noMatch(report)
            } else {
                let count = report.suggestions.count
                HStack {
                    Text(report.total > count ? "Top \(count) of \(report.total) tasks" : report.total == 1 ? "1 task fits" : "\(report.total) tasks fit")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    if report.waiting > 0 {
                        Button {
                            guard let view = TaskViewRule.starters.first(where: { $0.state == .waiting }) else { return }
                            model.modal = nil
                            model.go(.tasks, id: view.id)
                        } label: {
                            InfoTag("\(report.waiting) waiting", symbol: "link", color: .amber, dense: true)
                        }.buttonStyle(.plain).help("Show all tasks with outstanding prerequisites")
                    }
                    Menu {
                        Picker("Sort", selection: $shortest) {
                            Text("Suggested").tag(false)
                            Text("Shortest first").tag(true)
                        }
                        Divider()
                        Toggle("Include Inbox", isOn: $inbox)
                    } label: {
                        Label(shortest ? "Shortest first" : "Suggested", systemImage: "arrow.up.arrow.down")
                    }.menuStyle(.borderlessButton).fixedSize().help("Sort and include inbox tasks")
                }.foregroundStyle(.mutedInk)
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(report.suggestions) { suggestion in
                            FitRow(fit: suggestion) { reserve(suggestion, options: options) }
                        }
                    }.padding(.horizontal, 1).padding(.bottom, 3)
                }.id(report.suggestions.map(\.id))
            }
        } else if endingAt != nil {
            status("That opening changed", detail: "The schedule or the current time has changed. Check the next available place.")
        } else {
            let title = report.off ? "A day off" : report.ended ? "Working hours have ended" : "No free time"
            let caption = report.off ? "Choose another day or edit working hours in Planner." :
                "Try the next day. Existing blocks stay in place."
            VStack(spacing: 12) {
                Image(systemName: report.ended ? "moon.stars" : "calendar").font(.system(size: 28)).foregroundStyle(.tide)
                Text(title).font(.headline)
                Text(caption).foregroundStyle(.mutedInk)
                Button("Check next day") { day = planner.addingDays(1, to: day) }.buttonStyle(.borderedProminent)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var filters: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("Up to").foregroundStyle(.mutedInk).fixedSize()
                Picker("Maximum task length", selection: $maximum) {
                    Text("15m").tag(Optional(15))
                    Text("30m").tag(Optional(30))
                    Text("1h").tag(Optional(60))
                    Text("Full gap").tag(Int?.none)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 250)
            }
            Spacer(minLength: 0)
            Picker("Project", selection: $projectID) {
                Text("All projects").tag(UUID?.none)
                ForEach(model.projects.filter { !$0.archived }) { project in Text(project.name).tag(Optional(project.id)) }
            }.labelsHidden().frame(width: 192)
        }
    }

    private func status(_ title: String, detail: String) -> some View {
        VStack(spacing: 12) {
            Label(title, systemImage: "calendar.badge.exclamationmark").font(.headline)
            Text(detail).multilineTextAlignment(.center).foregroundStyle(.mutedInk)
            Button("Check again") {
                reset()
                model.tick()
                model.calendarConnection.load(around: day)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func noMatch(_ report: TaskFit.Report) -> some View {
        VStack(spacing: 12) {
            Text("No ready tasks fit this opening").font(.headline)
            HStack(spacing: 7) {
                if report.waiting > 0 { InfoTag("\(report.waiting) waiting", symbol: "link", color: .amber) }
                if report.tooLong > 0 { InfoTag("\(report.tooLong) outside this slot", symbol: "timer", color: .mutedInk) }
                if report.missedDeadlines > 0 { InfoTag("\(report.missedDeadlines) past due", symbol: "flag", color: .coral) }
            }
            if report.waiting + report.tooLong + report.missedDeadlines == 0 {
                Text(inbox ? "Choose an untimed task for this day or add one to the Inbox." :
                    "Try including the Inbox or selecting another date.")
                    .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
            }
            HStack {
                if maximum != nil || projectID != nil || !inbox || endingAt != nil {
                    Button("Reset filters") { reset() }
                }
                Button("Add task") {
                    model.newTask(day: day)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reset() {
        maximum = nil; shortest = false; inbox = true; projectID = nil; endingAt = nil; issue = nil
    }

    private func reserve(_ fit: TaskFit, options: TaskFit.Options) {
        do {
            try model.calendarConnection.check([fit.change], allowConflicts: false)
            try fit.reserve(options: options, in: model.db, calendarBlocks: model.calendarConnection.blocks)
            model.reload()
            model.modal = nil
            let label = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            model.toast("Reserved \(label) at \(Display.time(fit.opening.start))") { [weak model] in
                model?.write { try Planner().apply([fit.change.reversed], to: $0, allowConflicts: true) }
            }
        } catch {
            model.tick()
            model.reload()
            issue = error.localizedDescription
        }
    }
}
