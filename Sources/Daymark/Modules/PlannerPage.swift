import SwiftUI
import DaymarkCore
import UniformTypeIdentifiers

enum PlannerScope: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month"
    var id: String { rawValue }
}

enum PlannerPreference {
    static let start = "planner.workStart"
    static let end = "planner.workEnd"
    static let gap = "planner.workGap"

    static func hours(start: Int, end: Int) -> Range<Int> {
        (0..<1440).contains(start) && end <= 1440 && end > start ? start..<end : 540..<1020
    }
}

/// Shared by the timeline, month and tray. Every change goes through the same
/// conflict checks and undo path, including moves made without a pointer.
struct PlannerActions {
    let openDay: (Date) -> Void
    let add: (Date, Int?, Int) -> Void
    let edit: (WorkItem) -> Void
    let position: (WorkItem) -> Void
    let move: (UUID, Date?, Int?) -> Void
    let toggle: (WorkItem) -> Void
}

private enum PlannerDialog: Identifiable {
    case preview, slot(WorkItem), calendars, event(UUID)
    var id: String {
        switch self {
        case .preview: return "preview"
        case .calendars: return "calendars"
        case .event(let id): return "event-\(id)"
        case .slot(let item): return item.id.uuidString
        }
    }
}

struct PlannerScrollTarget: Equatable {
    let id = UUID()
    let minute: Int
}

struct PlannerPage: View {
    @EnvironmentObject private var model: Workspace
    @AppStorage("planner.scope") private var scope: PlannerScope = .day
    @AppStorage("planner.tray") private var showTray = true
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.end) private var end = 1020
    @State private var date = Calendar.current.startOfDay(for: Date())
    @State private var datePicker = false
    @State private var trayPopover = false
    @State private var dialog: PlannerDialog?
    @State private var pending: PlannerChange?
    @State private var scroll: PlannerScrollTarget?
    private let planner = Planner()

    private var hours: Range<Int> { PlannerPreference.hours(start: start, end: end) }
    private var actions: PlannerActions {
        PlannerActions(openDay: { day in date = day; scope = .day },
                       add: { day, minute, duration in
                           trayPopover = false
                           if let minute, planner.date(on: day, minute: minute) == nil {
                               model.toast("This time is skipped by the clock change.")
                           } else { model.newTask(day: day, minute: minute, duration: duration) }
                       },
                       edit: { task in
                           trayPopover = false
                           if !CalendarBusySpan.isBlock(task.id) { model.editTask(task) }
                       },
                       position: { task in
                           trayPopover = false
                           dialog = CalendarBusySpan.isBlock(task.id) ? .event(task.id) : .slot(task)
                       },
                       move: move,
                       toggle: { task in if !CalendarBusySpan.isBlock(task.id) { model.toggle(task) } })
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let canDock = width >= (scope == .day ? 686 : 744)
            let trayWidth = min(290, max(222, width * 0.29))
            VStack(spacing: 12) {
                toolbar(canDock: canDock, compact: width < 665)
                if !model.calendarConnection.ready(for: date) && !model.calendarConnection.loading {
                    Button("Check Calendar access before scheduling", systemImage: "exclamationmark.triangle") {
                        dialog = .calendars
                    }.buttonStyle(.plain).foregroundStyle(.amber).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(alignment: .top, spacing: 14) {
                    calendar
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .panel(padding: 0)
                    if canDock && showTray {
                        PlannerTray(date: date, actions: actions, docked: true)
                            .frame(width: trayWidth)
                            .panel(padding: 0)
                    }
                }
            }
        }
        .onChange(of: date, initial: true) { model.calendarConnection.load(around: date) }
        .onChange(of: dialog?.id) { if dialog == nil { model.calendarConnection.load(around: date) } }
        .onChange(of: model.location, initial: true) { _, location in
            guard location.page == .planner else { return }
            if let id = location.id, model.calendarConnection.isBlock(id) {
                date = planner.calendar.startOfDay(for: location.date ?? model.now)
                scope = .day
                if let minute = model.calendarConnection.blocks.first(where: { $0.id == id })?.minute {
                    scroll = PlannerScrollTarget(minute: minute)
                }
                dialog = .event(id)
            } else if let id = location.id, let task = model.item(WorkItem.self, id: id) {
                date = planner.calendar.startOfDay(for: task.day ?? location.date ?? model.now)
                scope = .day
                if let minute = task.minute { scroll = PlannerScrollTarget(minute: minute) }
                else { dialog = .slot(task) }
            } else if let linked = location.date {
                date = planner.calendar.startOfDay(for: linked)
                scope = .day
            } else {
                date = planner.calendar.startOfDay(for: model.now)
            }
        }
        .sheet(item: $dialog) { sheet in
            switch sheet {
            case .event(let id):
                CalendarEventDetails(id: id)
            case .calendars:
                CalendarConnectionSheet()
            case .preview:
                PlannerPreviewSheet(date: date, initialHours: hours) { changes in
                    dialog = nil
                    apply(changes)
                }
            case .slot(let task):
                PlannerSlotSheet(task: task, date: date, hours: hours) { change, override in
                    dialog = nil
                    apply([change], allowConflicts: override)
                }
            }
        }
        .alert("Keep this schedule?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { change in
            Button("Cancel", role: .cancel) {}
            Button("Move Anyway") { apply([change], allowConflicts: true) }
        } message: { change in
            let warnings = planner.warnings(for: change.after, tasks: model.planningTasks)
            Text(([change.after.title] + warnings.prefix(4)).joined(separator: "\n"))
        }
    }

    @ViewBuilder private var calendar: some View {
        let tints = Dictionary(uniqueKeysWithValues: model.projects.map { ($0.id, Color.project($0.tint)) })
        if scope == .month {
            PlannerMonth(date: date, tints: tints, actions: actions)
        } else {
            PlannerTimeline(date: date, week: scope == .week, hours: hours, scroll: scroll, tints: tints, actions: actions)
        }
    }

    @ViewBuilder private func toolbar(canDock: Bool, compact: Bool) -> some View {
        if compact {
            VStack(spacing: 4) {
                ModuleToolbar {
                    dateControls
                    Spacer(minLength: 0)
                    calendarsButton
                    addButton
                }
                ModuleToolbar {
                    scopePicker
                    Spacer(minLength: 0)
                    trayButton(canDock: canDock)
                    planButton
                }
            }
        } else {
            ModuleToolbar {
                dateControls
                Spacer(minLength: 0)
                scopePicker
                calendarsButton
                trayButton(canDock: canDock)
                planButton
                addButton
            }
        }
    }

    private var dateControls: some View {
        HStack(spacing: 3) {
            IconButton("Previous \(scope.rawValue.lowercased())", "chevron.left") { navigate(-1) }
            IconButton("Next \(scope.rawValue.lowercased())", "chevron.right") { navigate(1) }
            Button { datePicker.toggle() } label: {
                HStack(spacing: 5) {
                    Text(date, format: .dateTime.month(.wide).year())
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.mutedInk)
                }
                .padding(.horizontal, 5).frame(minHeight: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Go to date")
            .popover(isPresented: $datePicker) {
                DatePicker("Go to date", selection: Binding(get: { date }, set: { value in
                    date = planner.calendar.startOfDay(for: value)
                    datePicker = false
                }), displayedComponents: .date)
                .labelsHidden().datePickerStyle(.graphical).padding(14)
            }
            Button("Today") {
                date = planner.calendar.startOfDay(for: model.now)
                scroll = PlannerScrollTarget(minute: planner.minute(of: model.now))
            }.padding(.leading, 4)
        }
    }

    private var calendarsButton: some View {
        let connection = model.calendarConnection
        return Button { dialog = .calendars } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "calendar").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(connection.chosen.isEmpty ? Color.mutedInk : .tide)
                if !connection.ready(for: date) {
                    Circle().fill(connection.loading ? Color.brand : .amber)
                        .frame(width: 7, height: 7).offset(x: 2, y: 2)
                }
            }.frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Calendars and export")
            .help("Calendars and export · " + connection.status)
    }

    private var addButton: some View {
        IconButton("Add a task on \(date.formatted(date: .abbreviated, time: .omitted))", "plus") { actions.add(date, nil, 30) }
    }

    private var scopePicker: some View {
        Picker("Calendar view", selection: $scope) {
            ForEach(PlannerScope.allCases) { choice in Text(choice.rawValue).tag(choice) }
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private func trayButton(canDock: Bool) -> some View {
        IconButton(canDock && showTray ? "Hide unscheduled tasks" : "Show unscheduled tasks",
                   canDock && showTray ? "sidebar.right" : "tray") {
            if canDock { showTray.toggle() } else { trayPopover.toggle() }
        }
        .popover(isPresented: $trayPopover) {
            PlannerTray(date: date, actions: actions, docked: false)
                .frame(width: 284, height: 380)
        }
    }

    private var planButton: some View {
        Button("Plan…", systemImage: "calendar.badge.clock") { dialog = .preview }
            .buttonStyle(.borderedProminent).fixedSize()
            .help("Preview time blocks for unscheduled tasks")
    }

    private func navigate(_ direction: Int) {
        switch scope {
        case .day: date = planner.addingDays(direction, to: date)
        case .week: date = planner.addingDays(direction * 7, to: date)
        case .month:
            if let month = planner.calendar.date(byAdding: .month, value: direction, to: date) { date = month }
        }
    }

    private func move(id: UUID, day: Date?, minute: Int?) {
        guard let item = model.item(WorkItem.self, id: id) else { return }
        let change = PlannerChange(item, day: day, minute: minute)
        guard change.after != change.before else { return }
        if planner.warnings(for: change.after, tasks: model.planningTasks).isEmpty { apply([change]) }
        else { pending = change }
    }

    private func apply(_ changes: [PlannerChange], allowConflicts: Bool = false) {
        guard !changes.isEmpty else { return }
        let planner = planner
        guard model.write({ db in
            try model.calendarConnection.check(changes, allowConflicts: allowConflicts)
            try planner.apply(changes, to: db, allowConflicts: allowConflicts)
        }) else { return }
        if let first = changes.first?.after {
            if let day = first.day { date = day }
            if let minute = first.minute { scroll = PlannerScrollTarget(minute: minute) }
        }
        let label: String
        if changes.count > 1 { label = "Scheduled \(changes.count) tasks" }
        else if let day = changes[0].after.day {
            label = "Moved to " + day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                + (changes[0].after.minute.map { " at " + Display.time($0) } ?? "")
        } else { label = "Returned to Inbox" }
        model.toast(label) { [weak model] in
            model?.write { try planner.apply(changes.map(\.reversed), to: $0, allowConflicts: true) }
        }
    }
}

struct PlannerTaskMenu: View {
    let item: WorkItem
    let actions: PlannerActions

    var body: some View {
        Button(item.isDone ? "Reopen" : "Complete") { actions.toggle(item) }
        Button("Edit Task…") { actions.edit(item) }
        Button("Schedule…") { actions.position(item) }
        if item.minute != nil { Button("Remove Time") { actions.move(item.id, item.day, nil) } }
        if item.day != nil { Button("Move to Inbox") { actions.move(item.id, nil, nil) } }
    }
}

private extension UTType {
    static let daymarkPlannerTask = UTType(exportedAs: "app.daymark.planner-task")
}

extension View {
    /// Only a UUID crosses the drag boundary, and only within this process.
    func plannerDrag(_ item: WorkItem) -> some View {
        onDrag {
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: UTType.daymarkPlannerTask.identifier,
                                                visibility: .ownProcess) { completed in
                completed(Data(item.id.uuidString.utf8), nil)
                return nil
            }
            return provider
        } preview: {
            Label(item.title, systemImage: "clock").font(.system(size: 13, weight: .medium))
                .lineLimit(1).padding(10).frame(maxWidth: 240).background(.paper, in: RoundedRectangle(cornerRadius: 9))
        }
    }

    func plannerDrop(hover: @escaping (CGPoint?) -> Void, perform: @escaping (UUID, CGPoint) -> Void) -> some View {
        onDrop(of: [.daymarkPlannerTask], delegate: PlannerDrop(hover: hover, perform: perform))
    }
}

private struct PlannerDrop: DropDelegate {
    let hover: (CGPoint?) -> Void
    let perform: (UUID, CGPoint) -> Void
    func dropEntered(info: DropInfo) { hover(info.location) }
    func dropExited(info: DropInfo) { hover(nil) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        hover(info.location)
        return DropProposal(operation: .move)
    }
    func performDrop(info: DropInfo) -> Bool {
        hover(nil)
        let point = info.location
        guard let source = info.itemProviders(for: [.daymarkPlannerTask]).first else { return false }
        source.loadDataRepresentation(forTypeIdentifier: UTType.daymarkPlannerTask.identifier) { data, _ in
            guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return }
            DispatchQueue.main.async { perform(id, point) }
        }
        return true
    }
}
