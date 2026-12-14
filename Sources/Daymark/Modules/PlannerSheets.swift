import SwiftUI
import DaymarkCore

struct PlannerSlotSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    private enum Assignment: String, CaseIterable { case timed = "Time block", dated = "Date only", inbox = "Inbox" }
    let task: WorkItem
    let hours: Range<Int>
    let save: (PlannerChange, Bool) -> Void
    @State private var selected: Date
    @State private var clock: Date
    @State private var duration: String
    @State private var assignment = Assignment.timed
    @State private var hint: String?
    @State private var initialSuggestion = true
    private let planner = Planner()

    init(task: WorkItem, date: Date, hours: Range<Int>, save: @escaping (PlannerChange, Bool) -> Void) {
        self.task = task
        self.hours = hours
        self.save = save
        _selected = State(initialValue: task.minute == nil ? date : task.day ?? date)
        let minute = task.minute ?? hours.lowerBound
        _clock = State(initialValue: Planner().date(on: Date(timeIntervalSince1970: 0), minute: minute) ?? date)
        _duration = State(initialValue: String(task.duration))
    }

    var body: some View {
        let day = assignment == .inbox ? nil : planner.calendar.startOfDay(for: selected)
        let minute = assignment == .timed ? planner.minute(of: clock) : nil
        let estimate = Int(duration) ?? 0
        let change = PlannerChange(task, day: day, minute: minute, duration: estimate)
        let invalidTime = minute.map { planner.date(on: selected, minute: $0) == nil } ?? false
        let valid = (1...1440).contains(estimate) && !invalidTime
        let available = assignment != .timed || model.calendarConnection.ready(for: selected)
        let warnings = planner.warnings(for: change.after, tasks: model.planningTasks)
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
                Button(warnings.isEmpty ? "Save" : "Save Anyway") { save(change, !warnings.isEmpty) }
                    .keyboardShortcut(.defaultAction).disabled(!valid || !available || change.before == change.after)
            }
        }
        .padding(24).frame(width: 440)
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
        .onChange(of: duration) { _, _ in hint = nil }
        .onChange(of: clock) { _, _ in hint = nil }
    }

    private func suggest(on date: Date, quietly: Bool = false) {
        var item = task
        item.day = date
        item.minute = nil
        item.duration = Int(duration) ?? task.duration
        item.completedAt = nil
        let occupied = model.planningTasks.filter { $0.id != task.id && $0.minute != nil }
        let request = PlannerRequest(day: date, now: model.now, start: hours.lowerBound, end: hours.upperBound, includeBacklog: false)
        let preview = planner.preview(tasks: occupied + [item], request: request)
        if let start = preview.changes.first?.after.minute,
           let value = planner.date(on: Date(timeIntervalSince1970: 0), minute: start) {
            hint = nil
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
    private let apply: ([PlannerChange]) -> Void
    private let planner = Planner()

    init(date: Date, initialHours: Range<Int>, apply: @escaping ([PlannerChange]) -> Void) {
        _anchor = State(initialValue: date)
        _start = State(initialValue: initialHours.lowerBound)
        _end = State(initialValue: initialHours.upperBound)
        self.apply = apply
    }

    var body: some View {
        let request = PlannerRequest(day: anchor, now: model.now, days: days, start: start, end: end, gap: gap,
                                     skipWeekends: days > 1 && weekends, includeBacklog: backlog, excluded: excluded)
        let available = model.calendarConnection.ready(for: anchor, days: days)
        let preview = planner.preview(tasks: model.planningTasks, request: request)
        VStack(alignment: .leading, spacing: 14) {
            Text("Plan open time").font(.system(size: 20, weight: .semibold))
            Text("Place untimed tasks in open slots. Deadlines come first. Tasks with a date stay on that day.")
                .font(.system(size: 13)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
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
                Text("Hours")
                timePicker("Start", value: $start, from: 0)
                Text("to")
                timePicker("End", value: $end, from: 30)
                Spacer()
                Picker("Break", selection: $gap) {
                    Text("None").tag(0)
                    ForEach([5, 10, 15, 30], id: \.self) { gap in Text("\(gap) min").tag(gap) }
                }.frame(width: 128)
            }
            HStack(spacing: 18) {
                Toggle("Include Inbox", isOn: $backlog)
                if days > 1 { Toggle("Skip weekends", isOn: $weekends) }
                Spacer()
                if !excluded.isEmpty { Button("Include all") { excluded.removeAll() }.buttonStyle(.link) }
            }
            Divider()
            if !available {
                EmptyPanel("Checking availability", symbol: "calendar", message: model.calendarConnection.status)
                    .frame(height: 198)
            } else if !request.valid {
                EmptyPanel("Check working hours", symbol: "clock", message: "Set the end later than the start.")
                    .frame(height: 198)
            } else if preview.changes.isEmpty && preview.deferred.isEmpty && excluded.isEmpty {
                EmptyPanel("Nothing to place", symbol: "calendar.badge.checkmark",
                           message: "Choose a day with untimed tasks or include your Inbox.").frame(height: 198)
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
                Button(preview.changes.isEmpty ? "Save hours" : "Apply plan") {
                    savedStart = start
                    savedEnd = end
                    savedGap = gap
                    apply(preview.changes)
                }.keyboardShortcut(.defaultAction).disabled(!request.valid || !available)
            }
        }
        .onChange(of: anchor, initial: true) { model.calendarConnection.load(around: anchor) }
        .onAppear { gap = savedGap }
        .padding(24).frame(width: 518)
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
                    Text("Couldn’t fit").font(.system(size: 13, weight: .semibold)).padding(.top, 3)
                    ForEach(preview.deferred) { result in
                        HStack {
                            Text(result.item.title).lineLimit(1)
                            Spacer()
                            Text(result.reason).font(.system(size: 12)).foregroundStyle(.mutedInk)
                        }.help(result.item.title)
                    }
                }
                if !excluded.isEmpty {
                    Text("Left out").font(.system(size: 13, weight: .semibold)).padding(.top, 3)
                    ForEach(model.tasks.filter { excluded.contains($0.id) }) { item in
                        Toggle(item.title, isOn: include(item.id)).lineLimit(1)
                    }
                }
            }.padding(.trailing, 10).padding(.vertical, 4)
        }.frame(height: 198)
    }

    private func include(_ id: UUID) -> Binding<Bool> {
        Binding(get: { !excluded.contains(id) }, set: { value in
            if value { excluded.remove(id) } else { excluded.insert(id) }
        })
    }
}
