import DaymarkCore
import SwiftUI

struct ReturnComposer: View {
    enum Initial {
        case new(Date?, example: Bool)
        case adjust(ReturnWindow, WorkItem, WorkItem)
    }

    struct Input {
        let id = UUID()
        var title = ""
        var minutes = "15"
        var linked: WorkItem?

        var choice: ReturnRequest.Choice {
            if let linked { return .existing(linked) }
            return .create(id: id, title: title, minutes: Int(minutes) ?? 0)
        }
        var valid: Bool {
            linked != nil || (!choice.title.isEmpty && choice.title.count <= 240 &&
                              (1...1440).contains(Int(minutes) ?? 0))
        }
    }

    private enum Side: Int, Identifiable {
        case launch, check
        var id: Int { rawValue }
    }

    @EnvironmentObject private var model: Workspace
    @State private var day: Date
    @State private var clock: Date
    @State private var launch: Input
    @State private var check: Input
    @State private var wait: String
    @State private var grace: String
    @State private var nextDay: Bool
    @State private var prior: ReturnWindow?
    @State private var choosing: Side?
    @State private var problem: String?
    @State private var busy = false
    @State private var options: ReturnOptions?
    private let planner = Planner()

    init(initial: Initial) {
        let selected: Date, earliest: Int
        let first: Input, last: Input
        var saved: ReturnWindow?
        switch initial {
        case .new(let date, let sample):
            let today = Calendar.current.startOfDay(for: Date())
            let proposed = sample ? Planner().addingDays(1, to: today) : today
            selected = max(today, date.map { Calendar.current.startOfDay(for: $0) } ?? proposed)
            earliest = sample ? 540 : 0
            first = Input(title: sample ? "Start render" : "")
            last = Input(title: sample ? "Check result" : "")
        case .adjust(let link, let a, let b):
            selected = a.day ?? Calendar.current.startOfDay(for: link.launch.start)
            earliest = 0
            first = Input(linked: a)
            last = Input(linked: b)
            saved = link
        }
        _day = State(initialValue: selected)
        let base = Date(timeIntervalSince1970: 0)
        _clock = State(initialValue: Planner().date(on: base, minute: earliest) ?? base)
        _launch = State(initialValue: first)
        _check = State(initialValue: last)
        _wait = State(initialValue: String(saved?.processMinutes ?? 75))
        _grace = State(initialValue: String(saved?.graceMinutes ?? 30))
        _nextDay = State(initialValue: saved?.nextDay ?? false)
        _prior = State(initialValue: saved)
    }

    private var started: Bool { prior.map { $0.launch.start <= Date() } ?? false }
    private var valid: Bool {
        launch.valid && check.valid && launch.choice.id != check.choice.id &&
            (1...1440).contains(Int(wait) ?? 0) && (0...1440).contains(Int(grace) ?? -1)
    }
    private var changed: Bool {
        if let prior, model.item(ReturnWindow.self, id: prior.id) != prior { return true }
        return [launch.linked, check.linked].compactMap { $0 }.contains { model.dependencies.items[$0.id] != $0 }
    }

    var body: some View {
        Group {
            if let options {
                ReturnChoices(options: options) {
                    self.options = nil
                    model.reload()
                }
            } else {
                editor
            }
        }
        .sheet(item: $choosing) { side in
            let other = side == .launch ? check.linked?.id : launch.linked?.id
            ReturnTaskPicker(day: day, nextDay: side == .check && nextDay, excluding: other) { item in
                if side == .launch { launch.linked = item }
                else { check.linked = item }
                problem = nil
                choosing = nil
            }
        }
        .onChange(of: day, initial: true) { model.calendarConnection.load(around: day) }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 11) {
            ModuleToolbar {
                Button("Back", systemImage: "chevron.left") { model.go(.returnWindows, id: prior?.id) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Find times", systemImage: "calendar.badge.clock") { search() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!valid || changed)
            }
            if changed {
                HStack {
                    Text("The saved pair or a task changed.").foregroundStyle(.amber)
                    Spacer()
                    Button("Reload tasks") { refresh() }
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    schedule
                    assignments
                    rules
                    Text("New visits become ordinary Planner tasks only after you review the times. Existing bookings keep their exact starts. Each visit stays within one workday.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }.padding(.bottom, 20)
            }
        }.disabled(busy)
    }

    private var schedule: some View {
        let context = model.returnContext(on: day, previous: prior)
        let hours = model.weeklyHours?.hours(on: day)
        let start = hours?.start ?? context.start
        let end = hours?.end ?? context.end
        let calendar = model.calendarConnection
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                DatePicker("First visit", selection: $day, displayedComponents: .date).disabled(started)
                Spacer(minLength: 10)
                DatePicker("No earlier than", selection: $clock, displayedComponents: .hourAndMinute).disabled(started)
            }
            Toggle("Allow the return on the following day", isOn: $nextDay)
            TagFlow {
                InfoTag(hours?.working == false ? "Day off" : "\(Display.time(start))–\(Display.time(end))",
                        symbol: "briefcase", color: hours?.working == false ? .amber : .tide)
                if context.gap > 0 { InfoTag("Gap " + Display.minutes(context.gap), color: .tide) }
                if calendar.chosen.isEmpty || !calendar.enabled {
                    InfoTag("Daymark only", symbol: "calendar", color: .mutedInk)
                } else if calendar.ready(for: day, days: nextDay ? 2 : 1) {
                    InfoTag("Selected calendars", symbol: "calendar", color: .returnInk)
                } else {
                    InfoTag("Checking calendars", symbol: "calendar", color: .amber)
                }
            }
        }.panel()
    }

    private var assignments: some View {
        VStack(alignment: .leading, spacing: 14) {
            input($launch, side: .launch)
            Divider()
            input($check, side: .check)
        }.panel()
    }

    private func input(_ draft: Binding<Input>, side: Side) -> some View {
        let first = side == .launch
        let label = first ? "Start task" : "Return task"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(label, systemImage: first ? "play.circle" : "arrow.uturn.backward.circle")
                    .font(.headline).foregroundStyle(first ? Color.tide : .returnInk)
                Spacer()
                if prior == nil {
                    if draft.wrappedValue.linked != nil {
                        Button("Create new") { draft.wrappedValue.linked = nil }
                    }
                    Button("Use task…") { choosing = side }
                        .accessibilityLabel(first ? "Choose a start task" : "Choose a return task")
                }
            }
            if let item = draft.wrappedValue.linked {
                HStack {
                    Text(verbatim: item.title).fontWeight(.medium).lineLimit(3).help(item.title)
                    Spacer()
                    if let assigned = item.day {
                        Text(ReturnText.day(assigned)).foregroundStyle(.mutedInk)
                        if let minute = item.minute { Text(Display.time(minute)).monospacedDigit() }
                    } else { InfoTag("Inbox", color: .mutedInk) }
                    Text(Display.minutes(item.duration)).monospacedDigit().frame(width: 70, alignment: .trailing)
                }
            } else {
                HStack(spacing: 10) {
                    TextField(first ? "Start render" : "Check result", text: draft.title)
                        .textFieldStyle(.roundedBorder).accessibilityLabel(label + " title")
                    minuteField(draft.minutes, title: label + " duration")
                }
            }
        }
    }

    private func minuteField(_ value: Binding<String>, title: String) -> some View {
        HStack(spacing: 6) {
            TextField("Minutes", text: value).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .frame(width: 59).monospacedDigit().accessibilityLabel(title + " in minutes")
            Text("min").foregroundStyle(.mutedInk).frame(width: 26, alignment: .leading)
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Unattended time after setup")
                Spacer()
                minuteField($wait, title: "Unattended time")
            }
            HStack {
                Text("Start the return within")
                Spacer()
                minuteField($grace, title: "Latest start after readiness")
            }
            let caption = started
                ? "The first visit stays in place. The original timing rules still apply."
                : "Wait at least 1 minute. Allow 0–1,440 minutes to begin the second visit. Flexible starts use quarter hours."
            Text(caption).font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.disabled(started).panel()
    }

    private func search() {
        let request = ReturnRequest(launch: launch.choice, check: check.choice, day: day,
                                    earliest: planner.minute(of: clock), processMinutes: Int(wait) ?? 0,
                                    graceMinutes: Int(grace) ?? -1, nextDay: nextDay, replacing: prior)
        let context = model.returnContext(on: day, previous: prior)
        let url = model.db.url
        problem = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let found = try await Task.detached(priority: .userInitiated) {
                    try ReturnService(Database(url: url)).options(request, context: context)
                }.value
                guard model.returnAvailable else { return }
                options = found
            } catch {
                model.reload()
                problem = error.localizedDescription
            }
        }
    }

    private func refresh() {
        model.reload()
        if let prior, let latest = model.item(ReturnWindow.self, id: prior.id) {
            self.prior = latest
            wait = String(latest.processMinutes)
            grace = String(latest.graceMinutes)
            nextDay = latest.nextDay
        }
        if let id = launch.linked?.id, let fresh = model.dependencies.items[id] {
            launch.linked = fresh
            if let newDay = fresh.day { day = newDay }
        }
        if let id = check.linked?.id { check.linked = model.dependencies.items[id] }
        problem = nil
    }
}

struct ReturnTaskPicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let day: Date
    let nextDay: Bool
    let excluding: UUID?
    let choose: (WorkItem) -> Void

    private var eligible: [WorkItem] {
        let tomorrow = Planner().addingDays(1, to: day)
        let reservations = Set(model.items(ReturnWindow.self).flatMap(\.taskIDs))
        let trip = Set(model.items(DispatchPlan.self).flatMap { $0.booking?.blocks.map(\.id) ?? [] })
        let projects = Set(model.items(Project.self).filter { !$0.archived }.map(\.id))
        let focused = Set(model.items(FocusSession.self).filter(\.active).compactMap(\.taskID))
        return model.tasks.filter { item in
            !item.isDone && item.id != excluding && !reservations.contains(item.id) && !trip.contains(item.id) &&
            !focused.contains(item.id) && (item.projectID.map(projects.contains) ?? true) &&
            item.progress != .hold && item.repetition == .never && item.part == nil && item.nextID == nil &&
            (item.day == nil || item.belongs(to: day) || (nextDay && item.belongs(to: tomorrow))) &&
            (query.isEmpty || item.title.localizedCaseInsensitiveContains(query))
        }.sorted(by: WorkItem.plannedOrder)
    }

    var body: some View {
        let tasks = eligible
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Choose a task").font(.title3.weight(.semibold))
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Find by title", text: $query).textFieldStyle(.roundedBorder)
            Text("Inbox or selected dates. A timed task keeps its existing start.")
                .font(.callout).foregroundStyle(.mutedInk)
            if tasks.isEmpty {
                EmptyPanel("No eligible tasks", symbol: "calendar",
                           message: "Try a different day or create a task. Reserved, repeating and active Focus tasks stay in place.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(tasks) { item in
                    Button { choose(item) } label: {
                        HStack(spacing: 8) {
                            Text(verbatim: item.title).lineLimit(2).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(item.day.map(ReturnText.day) ?? "Inbox").foregroundStyle(.mutedInk)
                                .frame(width: 68, alignment: .trailing)
                            Text(item.minute.map(Display.time) ?? "—").frame(width: 49, alignment: .trailing)
                            Text(Display.minutes(item.duration)).frame(width: 60, alignment: .trailing)
                        }.padding(.vertical, 6).monospacedDigit().contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.title)
                }
            }
        }.padding(20).frame(width: 494, height: 410)
    }
}
