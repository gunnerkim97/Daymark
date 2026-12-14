import SwiftUI
import DaymarkCore

private enum ActivityMetric: String, CaseIterable {
    case completed = "Tasks", focus = "Focus"
    func value(_ day: DailyActivity) -> Int { self == .completed ? day.completed.count : day.minutes }
    func format(_ n: Int) -> String { self == .completed ? "\(n)" : Display.minutes(n) }
}

private struct ActivityChart: View {
    let data: [DailyActivity]
    let metric: ActivityMetric
    var selected: Date?
    let choose: (Date) -> Void
    @State private var hovering: Date?
    var body: some View {
        let peak = max(1, data.map(metric.value).max() ?? 0)
        GeometryReader { geo in
            let height = max(12, geo.size.height - 43)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(data) { row in
                    let count = metric.value(row)
                    let picked = selected.map { Calendar.current.isDate($0, inSameDayAs: row.day) } ?? false
                    let color = metric == .completed ? Color.good : .iris
                    let highlight = picked || hovering == row.day || (selected == nil && Calendar.current.isDateInToday(row.day))
                    Button { choose(row.day) } label: {
                        VStack(spacing: 6) {
                            Text(metric.format(count)).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                                .monospacedDigit().foregroundStyle(highlight ? .ink : .mutedInk)
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 5).fill(.wash.opacity(0.86))
                                RoundedRectangle(cornerRadius: 5).fill(highlight ? color : color.opacity(0.53))
                                    .frame(height: height * CGFloat(count) / CGFloat(peak))
                            }.frame(maxWidth: 36).frame(height: height)
                            Text(row.day, format: .dateTime.weekday(.abbreviated)).font(.system(size: 11, weight: highlight ? .semibold : .regular))
                                .foregroundStyle(highlight ? .ink : .mutedInk).lineLimit(1).minimumScaleFactor(0.72)
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                if picked { Capsule().fill(color).frame(width: 22, height: 2).offset(y: 4) }
                            }
                    }.buttonStyle(.plain).accessibilityAddTraits(picked ? .isSelected : []).onHover { hovering = $0 ? row.day : nil }
                        .accessibilityLabel(row.day.formatted(.dateTime.month().day()) + ", \(count) " + (metric == .completed ? "tasks completed" : "minutes focused"))
                        .help(row.day.formatted(.dateTime.month().day()) + "\n" + metric.format(count))
                }
            }
        }
    }
}

extension Workspace {
    func activity(through date: Date) -> [DailyActivity] {
        DailyActivity.series(through: date, tasks: tasks, sessions: items(FocusSession.self))
    }
}

struct ReviewWidget: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        let rows = model.activity(through: model.now)
        let total = rows.reduce(0) { $0 + $1.completed.count }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(total)").font(.system(size: 27, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("completed").foregroundStyle(.mutedInk)
                Spacer()
                if model.enabled(.focus) {
                    Label(Display.minutes(rows.reduce(0) { $0 + $1.minutes }), systemImage: "timer").foregroundStyle(.mutedInk).font(.system(size: 12))
                }
            }
            ActivityChart(data: rows, metric: .completed) { model.go(.review, date: $0) }
        }
    }
}

struct ReviewPage: View {
    @EnvironmentObject var model: Workspace
    @State private var metric = ActivityMetric.completed
    @State private var through = Date()
    @State private var selected = Date()
    @State private var pending: [PlannerChange] = []
    @State private var draft: DailyRecord?
    private var rows: [DailyActivity] { model.activity(through: through) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ModuleToolbar {
                    IconButton("Previous week", "chevron.left") { move(-7) }
                    Text(range).fontWeight(.medium)
                    IconButton("Next week", "chevron.right") { move(7) }.disabled(Calendar.current.isDateInToday(through))
                    Button("Today") { through = Date(); selected = Date() }
                    Spacer()
                    Picker("Measure", selection: $metric) {
                        ForEach(ActivityMetric.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 165)
                }
                VStack(alignment: .leading, spacing: 12) {
                    let count = rows.map(metric.value).reduce(0,+)
                    Text(metric.format(count) + (metric == .completed ? " completed" : " focused")).font(.system(size: 21, weight: .semibold))
                    ActivityChart(data: rows, metric: metric, selected: selected) { selected = $0 }.frame(height: 136)
                }.panel()
                if let day = rows.first(where: { Calendar.current.isDate($0.day, inSameDayAs: selected) }) {
                    review(day)
                }
            }.frame(maxWidth: 1060).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 15)
        }.onChange(of: model.selectedDate, initial: true) {
            selected = model.selectedDate ?? Date()
            if selected < (rows.first?.day ?? selected) { through = selected }
        }.alert("Move tasks past their deadlines?", isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }), presenting: pending) { changes in
            Button("Cancel", role: .cancel) {}
            Button("Move all") { apply(changes) }
            let safe = changes.filter { !Planner().isLate($0.after) }
            if !safe.isEmpty { Button("Move only tasks within deadline") { apply(safe) } }
        } message: { changes in
            let late = changes.filter { Planner().isLate($0.after) }
            Text("The following tasks would be late. Their deadlines will stay the same.\n" + late.prefix(4).map { $0.before.title }.joined(separator: "\n"))
        }.sheet(item: $draft) { entry in ReflectionEditor(record: entry).environmentObject(model) }
    }
    var range: String {
        let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return Planner().addingDays(-6, to: through).formatted(format) + " – " + through.formatted(format)
    }
    func move(_ delta: Int) {
        through = min(Date(), Planner().addingDays(delta, to: through))
        selected = through
    }
    @ViewBuilder func review(_ day: DailyActivity) -> some View {
        let record = model.items(DailyRecord.self).first { Calendar.current.isDate($0.day, inSameDayAs: selected) }
        ModuleToolbar {
            Text(day.day, format: .dateTime.weekday(.wide).month(.wide).day()).font(.system(size: 17, weight: .semibold))
            Spacer()
            Button(record == nil ? "Write reflection" : "Edit reflection", systemImage: "pencil") {
                draft = record ?? DailyRecord(day: day.day)
            }
        }
        if let record {
            VStack(alignment: .leading, spacing: 8) {
                if !record.win.isEmpty { Text(record.win).textSelection(.enabled) }
                if !record.next.isEmpty { Label(record.next, systemImage: "arrow.right").foregroundStyle(.mutedInk) }
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
        }
        if !day.remaining.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("\(day.remaining.count) unfinished").font(.headline)
                    Spacer()
                    Button(Calendar.current.isDateInToday(day.day) ? "Move to tomorrow" : "Move to today") { carry(day) }
                }
                ForEach(day.remaining.sorted(by: WorkItem.plannedOrder)) { task in TaskLine(task: task) }
            }.panel()
        }
        if !day.completed.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(day.completed.count) completed").font(.headline)
                ForEach(day.completed) { task in TaskLine(task: task, compact: true) }
            }.panel()
        }
        let sessions = model.items(FocusSession.self).filter { Calendar.current.isDate($0.endedAt ?? .distantPast, inSameDayAs: day.day) }
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                Text(Display.minutes(day.minutes) + " focused").font(.headline)
                ForEach(sessions) { session in
                    HStack {
                        Text(session.title).lineLimit(1)
                        Spacer()
                        Text(session.startedAt, style: .time)
                        Text(Display.minutes(session.accumulated / 60)).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                }
            }.panel()
        }
        if day.completed.isEmpty && day.remaining.isEmpty && sessions.isEmpty {
            EmptyPanel("A clear day", symbol: "leaf", message: "Completed tasks and finished sessions will appear here.").frame(height: 135)
        }
    }
    func carry(_ day: DailyActivity) {
        let date = Planner().addingDays(Calendar.current.isDateInToday(day.day) ? 1 : 0, to: Date())
        let changes = day.remaining.map { PlannerChange($0, day: date, minute: nil) }
        if changes.contains(where: { Planner().isLate($0.after) }) { pending = changes }
        else { apply(changes) }
    }
    func apply(_ changes: [PlannerChange]) {
        if model.write({ try Planner().apply(changes, to: $0, allowConflicts: true) }) {
            let moved = changes.count == 1 ? "Moved 1 task" : "Moved \(changes.count) tasks"
            let timed = changes.filter { $0.before.minute != nil }.count
            let detail = timed == 0 ? "" : timed == 1 ? " and cleared one start time" : " and cleared \(timed) start times"
            model.toast(moved + detail) {
                model.write { try Planner().apply(changes.map(\.reversed), to: $0, allowConflicts: true) }
            }
        }
    }
}

private struct ReflectionEditor: View {
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) var dismiss
    @State var record: DailyRecord
    @State private var create = false
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(record.day, format: .dateTime.weekday(.wide).month(.wide).day()).font(.title2.bold())
            Text("What went well?")
            TextField("One thing worth remembering", text: $record.win, axis: .vertical).lineLimit(3...7)
            Text("What comes next?")
            TextField("A first step", text: $record.next, axis: .vertical).lineLimit(2...5)
            if !record.next.isEmpty { Toggle("Also add this as a task for tomorrow", isOn: $create) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if model.write({ db in
                        try db.save(record)
                        if create && !record.next.isEmpty {
                            var task = WorkItem(title: record.next)
                            task.day = Planner().addingDays(1, to: Date())
                            try db.storeTask(task)
                        }
                    }) { dismiss() }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 465)
    }
}
