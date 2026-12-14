import SwiftUI
import DaymarkCore

struct PlannerSlotReview {
    let warnings: [String]
    let suggestion: PlannerRequest?
}

struct PlannerSlotSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    private enum Assignment: String, CaseIterable { case timed = "Time block", dated = "Date only", inbox = "Inbox" }
    @AppStorage(PlannerPreference.gap) private var gap = 0
    let task: WorkItem
    let hours: Range<Int>
    let save: (PlannerChange, PlannerSlotReview) -> Bool
    @State private var suggestion: (PlannerChange, PlannerRequest)?
    @State private var issue: String?
    @State private var selected: Date
    @State private var clock: Date
    @State private var duration: String
    @State private var assignment = Assignment.timed
    @State private var hint: String?
    @State private var initialSuggestion = true
    @State private var shownWarnings: [String] = []
    private let planner = Planner()

    init(task: WorkItem, date: Date, hours: Range<Int>, save: @escaping (PlannerChange, PlannerSlotReview) -> Bool) {
        self.task = task
        self.hours = hours
        self.save = save
        _selected = State(initialValue: task.minute == nil ? date : task.day ?? date)
        let minute = task.minute ?? hours.lowerBound
        _clock = State(initialValue: Planner().date(on: Date(timeIntervalSince1970: 0), minute: minute) ?? date)
        _duration = State(initialValue: String(task.duration))
    }

    private var currentChange: PlannerChange {
        let day = assignment == .inbox ? nil : planner.calendar.startOfDay(for: selected)
        let minute = assignment == .timed ? planner.minute(of: clock) : nil
        return PlannerChange(task, day: day, minute: minute, duration: Int(duration) ?? 0)
    }

    private var available: Bool { assignment != .timed || model.calendarConnection.ready(for: selected) }
    private var invalidTime: Bool {
        assignment == .timed && planner.date(on: selected, minute: planner.minute(of: clock)) == nil
    }

    var body: some View {
        let change = currentChange
        let minute = change.after.minute
        let estimate = change.after.duration
        let valid = (1...1440).contains(estimate) && !invalidTime
        let warnings = planner.moveWarnings(change, tasks: model.planningTasks, workHours: model.weeklyHours,
                                            returnWindows: model.items(ReturnWindow.self))
        VStack(alignment: .leading, spacing: 16) {
            Text("Schedule task").font(.system(size: 19, weight: .semibold))
            Text(task.title).font(.system(size: 14, weight: .medium)).lineLimit(3).textSelection(.enabled)
            Picker("Placement", selection: $assignment) {
                ForEach(Assignment.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }.labelsHidden().pickerStyle(.segmented)
            if assignment != .inbox {
                HStack {
                    DatePicker("Date", selection: $selected, displayedComponents: .date)
                    Spacer()
                    if assignment == .timed {
                        DatePicker("Start", selection: $clock, displayedComponents: .hourAndMinute)
                    }
                }
            }
            HStack(spacing: 6) {
                Text("Duration")
                TextField("Minutes", text: $duration).frame(width: 56)
                Text("min").foregroundStyle(.mutedInk)
                Spacer()
                ForEach([15, 30, 60], id: \.self) { amount in
                    Button(Display.minutes(amount)) { duration = String(amount) }
                }
            }
            if !available {
                Text(model.calendarConnection.status).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            } else if !valid {
                Text(invalidTime ? "The clock skips this time. Choose another start." : "Enter a duration between 1 and 1,440 minutes.")
                    .foregroundStyle(.coral)
            } else if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(warnings.prefix(3).enumerated()), id: \.offset) { _, warning in
                        Label(warning, systemImage: "exclamationmark.triangle").lineLimit(2)
                    }
                    if warnings.count > 3 { Text("And \(warnings.count - 3) more.") }
                }.foregroundStyle(.amber)
            } else if let minute {
                let finish = minute + estimate
                Text("Ends at " + Display.time(finish % 1440) + (finish >= 1440 ? " tomorrow" : ""))
                    .foregroundStyle(.mutedInk)
            }
            if let hint, assignment == .timed { Text(hint).font(.system(size: 12)).foregroundStyle(.amber) }
            HStack {
                if assignment == .timed {
                    Button("Find opening") { suggest(on: selected) }.disabled(!valid || !available)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(warnings.isEmpty ? "Save" : "Save Anyway", action: saveCurrent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.enabled(.planner) || !valid || !available || change.before == change.after)
            }
        }
        .padding(24).frame(width: 440)
        .alert("Review this time", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("OK") { issue = nil }
        } message: { Text(issue ?? "") }
        .onChange(of: selected, initial: true) {
            model.calendarConnection.load(around: selected)
            hint = nil
        }
        .onChange(of: available, initial: true) {
            if available && initialSuggestion {
                initialSuggestion = false
                if task.minute == nil { suggest(on: selected, quietly: true) }
            }
        }
        .onChange(of: warnings, initial: true) { _, current in shownWarnings = current }
        .onChange(of: duration) { _, _ in hint = nil }
        .onChange(of: clock) { _, _ in hint = nil }
    }

    // AppKit may retain the initial shortcut handler. Read the controls at
    // activation, and let the planner recheck exactly the warnings shown.
    private func saveCurrent() {
        let change = currentChange
        guard model.enabled(.planner), available, !invalidTime, change.before != change.after,
              (1...1440).contains(change.after.duration) else { return }
        let request = shownWarnings.isEmpty && suggestion?.0 == change ? suggestion?.1 : nil
        if !save(change, PlannerSlotReview(warnings: shownWarnings, suggestion: request)) {
            issue = model.errorText ?? "Review the selected time and try again."
            model.errorText = nil
        }
    }

    private func suggest(on date: Date, quietly: Bool = false) {
        var item = task
        item.day = planner.calendar.startOfDay(for: date)
        item.minute = nil
        item.duration = Int(duration) ?? task.duration
        item.completedAt = nil
        let request = PlannerRequest(day: date, start: hours.lowerBound, end: hours.upperBound, gap: gap,
                                     includeBacklog: false, workHours: model.weeklyHours)
        let preview = planner.opening(for: item, tasks: model.planningTasks, request: request)
        suggestion = nil
        if let start = preview.changes.first?.after.minute,
           let value = planner.date(on: Date(timeIntervalSince1970: 0), minute: start) {
            hint = nil
            suggestion = (PlannerChange(task, day: item.day, minute: start, duration: item.duration), request)
            clock = value
        } else if !quietly {
            hint = preview.deferred.first?.reason ?? "No opening during working hours."
        }
    }
}

struct PlannerPreviewSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PlannerPreference.start) private var savedStart = 540
    @AppStorage(PlannerPreference.end) private var savedEnd = 1020
    @AppStorage(PlannerPreference.gap) private var savedGap = 0
    @State private var start: Int
    @State private var end: Int
    @State private var days = 1
    @State private var gap = 0
    @State private var weekends = false
    @State private var backlog = true
    @State private var excluded: Set<UUID> = []
    @State private var anchor: Date
    @State private var editingWeek = false
    @State private var alert: String?
    @State private var shownChanges: [PlannerChange] = []
    private let apply: ([PlannerChange], PlannerRequest) -> Bool
    private let planner = Planner()

    init(date: Date, initialHours: Range<Int>, reviewed: @escaping ([PlannerChange], PlannerRequest) -> Bool) {
        _anchor = State(initialValue: date)
        _start = State(initialValue: initialHours.lowerBound)
        _end = State(initialValue: initialHours.upperBound)
        self.apply = reviewed
    }

    private var currentRequest: PlannerRequest {
        let profile = model.weeklyHours
        return PlannerRequest(day: anchor, days: days, start: profile == nil ? start : 0,
                              end: profile == nil ? end : 1440, gap: gap,
                              skipWeekends: profile == nil && days > 1 && weekends,
                              includeBacklog: backlog, excluded: excluded.union(model.items(ReturnWindow.self).flatMap(\.taskIDs)),
                              workHours: profile)
    }

    var body: some View {
        let profile = model.weeklyHours
        let request = currentRequest
        let available = model.calendarConnection.ready(for: anchor, days: days)
        let preview = planner.preview(tasks: model.planningTasks, request: request)
        let capacity = planner.capacities(tasks: model.planningTasks, request: request)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Plan open time").font(.system(size: 20, weight: .semibold))
                Spacer()
                Button("Working hours", systemImage: "clock.badge.checkmark") { editingWeek = true }
            }
            Text("Deadlines come first. Tasks with a date stay on that day.")
                .font(.system(size: 13)).foregroundStyle(.mutedInk)
            HStack {
                DatePicker("From", selection: $anchor, displayedComponents: .date)
                Spacer()
                Picker("Span", selection: $days) {
                    Text("1 day").tag(1)
                    Text("3 days").tag(3)
                    Text("7 days").tag(7)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 204)
            }
            HStack(spacing: 6) {
                if let profile {
                    let rule = profile.hours(on: anchor)
                    InfoTag("Weekly hours", symbol: "calendar", color: .tide)
                    if days == 1 && rule.working {
                        Text(Display.time(rule.start) + "–" + Display.time(rule.end)).monospacedDigit().foregroundStyle(.mutedInk)
                    } else if days > 1 {
                        let working = capacity.filter { !$0.off }.count
                        Text(working == 1 ? "1 workday" : "\(working) workdays").foregroundStyle(.mutedInk)
                    }
                } else {
                    Text("Hours")
                    timePicker("Start", value: $start, from: 0)
                    Text("to")
                    timePicker("End", value: $end, from: 30)
                }
                Spacer()
                Picker("Gap", selection: $gap) {
                    Text("None").tag(0)
                    ForEach([5, 10, 15, 30], id: \.self) { gap in Text("\(gap) min").tag(gap) }
                }.frame(width: 128)
            }
            HStack(spacing: 18) {
                Toggle("Include Inbox", isOn: $backlog)
                if profile == nil && days > 1 { Toggle("Skip weekends", isOn: $weekends) }
                Spacer()
                if !excluded.isEmpty { Button("Include all") { excluded.removeAll() }.buttonStyle(.link) }
            }
            if available && request.valid {
                WorkHoursCapacityLine(days: capacity, next: nextWorkday(capacity)) { anchor = $0 }
            } else {
                Divider()
            }
            if !available {
                EmptyPanel("Checking availability", symbol: "calendar", message: model.calendarConnection.status)
                    .frame(maxHeight: .infinity)
            } else if !request.valid {
                EmptyPanel("Check working hours", symbol: "clock", message: "Set the end later than the start.")
                    .frame(maxHeight: .infinity)
            } else if preview.changes.isEmpty && preview.deferred.isEmpty && excluded.isEmpty {
                EmptyPanel("Nothing to place", symbol: "calendar.badge.checkmark",
                           message: "Choose a day with untimed tasks or include your Inbox.").frame(maxHeight: .infinity)
            } else {
                results(preview)
            }
            Divider()
            HStack {
                if available && !preview.changes.isEmpty {
                    InfoTag("\(preview.changes.count) planned", symbol: "calendar.badge.checkmark", color: .good)
                    Label(Display.minutes(preview.changes.reduce(0) { $0 + $1.after.duration }), systemImage: "timer")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(preview.changes.isEmpty ? (profile == nil ? "Save hours" : "Done") : "Apply plan", action: applyCurrent)
                    .keyboardShortcut(.defaultAction).disabled(!model.enabled(.planner) || !request.valid || !available)
            }
        }
        .onChange(of: preview.changes, initial: true) { _, changes in shownChanges = changes }
        .onChange(of: anchor, initial: true) { model.calendarConnection.load(around: anchor) }
        .onAppear { gap = savedGap }
        .padding(21).frame(width: 536, height: 484)
        .sheet(isPresented: $editingWeek) {
            WorkHoursSheet(original: model.workHours, date: anchor, fallback: PlannerPreference.hours(start: start, end: end))
        }
        .alert("Review this plan", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK") { alert = nil }
        } message: { Text(alert ?? "") }
    }

    private func applyCurrent() {
        let request = currentRequest
        guard model.enabled(.planner), request.valid, model.calendarConnection.ready(for: anchor, days: days) else { return }
        // The transaction checks this exact set of visible changes against
        // the current request, task list and calendar before writing.
        guard apply(shownChanges, request) else {
            alert = model.errorText ?? "Check the plan again before applying."
            model.errorText = nil
            return
        }
        if !model.isPreview {
            if request.workHours == nil {
                savedStart = start
                savedEnd = end
            }
            savedGap = gap
        }
    }

    private func nextWorkday(_ capacity: [WorkHoursCapacity]) -> Date? {
        guard capacity.count == 1, capacity.first?.openMinutes == 0 else { return nil }
        let first = max(planner.addingDays(1, to: anchor), planner.calendar.startOfDay(for: model.now))
        guard let profile = model.weeklyHours else { return first }
        for offset in 0..<31 {
            let date = planner.addingDays(offset, to: first)
            if profile.hours(on: date).minutes > 0 { return date }
        }
        return nil
    }

    private func timePicker(_ label: String, value: Binding<Int>, from minute: Int) -> some View {
        Picker(label, selection: value) {
            ForEach(Array(stride(from: minute, through: 1410 + minute, by: 30)), id: \.self) { number in
                Text(Display.time(number)).monospacedDigit().tag(number)
            }
        }.labelsHidden().frame(width: 88)
    }

    private func results(_ preview: PlannerPreview) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(preview.changes) { change in
                    let item = change.after
                    HStack(spacing: 9) {
                        Toggle(item.title, isOn: include(item.id)).lineLimit(1)
                        Spacer(minLength: 4)
                        if days > 1, let date = item.day {
                            Text(date, format: .dateTime.weekday(.abbreviated).day()).foregroundStyle(.mutedInk)
                        }
                        if let start = item.minute {
                            Text("\(Display.time(start))–\(Display.time(start + item.duration))")
                                .monospacedDigit().foregroundStyle(.brand)
                        }
                    }.help(item.title)
                }
                if !preview.deferred.isEmpty {
                    let groups = Dictionary(grouping: preview.deferred, by: \.reason)
                    let reasons = groups.keys.sorted()
                    ForEach(reasons, id: \.self) { reason in
                        let items = groups[reason] ?? []
                        HStack(spacing: 8) {
                            InfoTag("\(items.count) unplaced", symbol: "clock", color: .amber)
                            if days > 1 || (reason != "Working hours have ended." && reason != "This date is a day off.") {
                                Text(reason).font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                                    .lineLimit(2)
                            }
                        }.padding(.top, 3)
                        ForEach(items) { result in
                            HStack(spacing: 10) {
                                Text(result.item.title).lineLimit(1)
                                Spacer(minLength: 1)
                                if let day = result.item.day {
                                    Text(day, format: .dateTime.weekday(.abbreviated).day())
                                        .foregroundStyle(.mutedInk).font(.system(size: 12))
                                } else { InfoTag("Inbox", color: .mutedInk, dense: true) }
                                Text(Display.minutes(result.item.duration)).font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.mutedInk).monospacedDigit()
                            }.help(result.item.title + "\n" + reason)
                        }
                    }
                }
                if !excluded.isEmpty {
                    Text("Left out").font(.system(size: 13, weight: .semibold)).padding(.top, 3)
                    // Distinct row IDs keep the lazy stack from reusing a timed
                    // suggestion when it moves to the unchecked group.
                    ForEach(model.tasks.filter { excluded.contains($0.id) }, id: \.id.uuidString) { item in
                        Toggle(item.title, isOn: include(item.id)).lineLimit(1)
                    }
                }
            }.padding(.trailing, 10).padding(.vertical, 4)
        }.frame(maxHeight: .infinity)
    }

    private func include(_ id: UUID) -> Binding<Bool> {
        Binding(get: { !excluded.contains(id) }, set: { value in
            if value { excluded.remove(id) } else { excluded.insert(id) }
        })
    }
}
