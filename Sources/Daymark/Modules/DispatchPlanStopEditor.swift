import DaymarkCore
import SwiftUI

struct ErrandStopEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var stop: ErrandStop
    @State private var issue: String?
    @State private var choosing = false
    @State private var query = ""
    let plan: DispatchPlan
    let save: (ErrandStop) -> Void
    private var adding: Bool { plan.stop(stop.id) == nil }

    init(value: ErrandStop, plan: DispatchPlan, save: @escaping (ErrandStop) -> Void) {
        _stop = .init(initialValue: value)
        self.plan = plan
        self.save = save
    }

    var body: some View {
        ErrandSheet(title: adding ? "Add a stop" : "Edit stop", error: issue) {
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    instructions
                    hours
                    if model.enabled(.tasks) { tasks }
                    else if stop.taskID != nil {
                        HStack {
                            Text("Tasks is off. Unlink this stop to edit the trip.")
                                .font(.callout).foregroundStyle(.mutedInk)
                            Spacer()
                            Button("Unlink") { stop.taskID = nil }
                        }.panel(padding: 13)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        } actions: {
            Button(adding ? "Add stop" : "Keep changes") { commit() }
                .buttonStyle(ErrandPrimary()).keyboardShortcut(.defaultAction)
        }
        .onAppear { focused = adding }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                TextField("Place or purpose", text: $stop.place)
                    .textFieldStyle(.roundedBorder).focused($focused).accessibilityLabel("Stop name")
                Text("Visit").foregroundStyle(.mutedInk)
                ErrandMinutes("Visit length", $stop.service, 1...1440).disabled(stop.taskID != nil)
            }
            HStack(spacing: 16) {
                let others = plan.stops.filter { $0.id != stop.id }
                if !others.isEmpty {
                    Picker("Only after", selection: $stop.after) {
                        Text("Any order").tag(UUID?.none)
                        ForEach(others) { value in Text(value.place).tag(Optional(value.id)) }
                    }.lineLimit(1)
                } else { Spacer(minLength: 0) }
                Toggle("Optional stop", isOn: $stop.optional).fixedSize()
                    .help("Try to include this stop. A required stop that depends on it will always keep it.")
            }
        }.panel(padding: 13)
    }

    private var hours: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Opening hours").font(.headline)
                Spacer()
                Toggle("Set hours", isOn: Binding(
                    get: { stop.first != .allDay || stop.second != nil },
                    set: { value in
                        stop.first = value ? .init(540, 1020) : .allDay
                        stop.second = nil
                    }))
            }
            if stop.first != .allDay || stop.second != nil {
                ErrandTimeWindow(name: "Open", span: $stop.first)
                if stop.second != nil {
                    ErrandTimeWindow(name: "Reopens", span: Binding(get: {
                        stop.second ?? ErrandWindow(780, 1020)
                    }, set: { stop.second = $0 }))
                    Button("Remove closure", systemImage: "minus.circle") {
                        if let end = stop.second?.closes { stop.first.closes = end }
                        stop.second = nil
                    }.buttonStyle(.plain).foregroundStyle(.dispatchInk)
                } else {
                    Button("Add a closure", systemImage: "plus.circle") { splitDay() }
                        .buttonStyle(.plain).foregroundStyle(.dispatchInk)
                        .disabled(stop.first.closes - stop.first.opens < 3)
                        .help("Split the day into two windows, for example to allow a lunch closure")
                }
            } else {
                Text("Open all day. Set hours to require the entire visit to fit a window.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.panel(padding: 13)
    }

    private func splitDay() {
        let first = stop.first
        let width = first.closes - first.opens
        guard width >= 3 else { return }
        let lunch = first.opens < 720 && first.closes > 780
        let closes = lunch ? 720 : first.opens + width / 3
        let reopens = lunch ? 780 : closes + min(60, width / 3)
        stop.first.closes = closes
        stop.second = .init(reopens, first.closes)
    }

    private var tasks: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Linked task").font(.headline)
                Spacer()
                if stop.taskID != nil {
                    Button("Unlink") { stop.taskID = nil }
                }
                Button(choosing ? "Hide tasks" : stop.taskID == nil ? "Choose task…" : "Change task…") {
                    choosing.toggle()
                }
            }
            if let id = stop.taskID {
                if let found = model.item(WorkItem.self, id: id), eligible(found), found.duration == stop.service {
                    ErrandValue(name: found.title, value: "\(found.duration) min", tint: .dispatchInk)
                    Text("The visit uses this task’s estimate. Its time is set only after you review and reserve the trip.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("This task changed or is unavailable. Choose a flexible task again or unlink it.")
                        .foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
                }
            }
            if choosing { choices }
        }.panel(padding: 13)
    }

    private func eligible(_ task: WorkItem) -> Bool {
        !task.isDone && task.minute == nil && task.repetition == .never && task.progress != .hold &&
        (task.day == nil || task.belongs(to: plan.day)) &&
        !plan.stops.contains { $0.id != stop.id && $0.taskID == task.id }
    }

    @ViewBuilder private var choices: some View {
        let tasks = model.tasks
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let values = tasks.lazy.filter { task in
            eligible(task) && (normalized.isEmpty || task.title.localizedCaseInsensitiveContains(normalized))
        }.prefix(12)
        TextField("Find a flexible task", text: $query).textFieldStyle(.roundedBorder)
        Text("Choose an open, untimed task for this day or one without a date. Recurring tasks and tasks on hold stay out.")
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        if values.isEmpty {
            Text("No matching tasks").font(.callout).foregroundStyle(.mutedInk)
        }
        ForEach(Array(values)) { task in
            Button {
                stop.taskID = task.id
                stop.service = task.duration
                choosing = false
            } label: {
                HStack {
                    Text(task.title).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer()
                    Text("\(task.duration) min").font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                        .frame(width: 72, alignment: .trailing)
                    Image(systemName: "plus.circle").foregroundStyle(.dispatchInk)
                }.frame(minHeight: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).help(task.title)
        }
        if values.count == 12 {
            Text("Showing 12 tasks. Type to narrow the list.").font(.caption).foregroundStyle(.mutedInk)
        }
    }

    private func commit() {
        stop.place = stop.place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stop.place.isEmpty, stop.place.count <= 120, stop.place.utf8.count <= 600,
              !stop.place.contains(where: \.isNewline) else {
            issue = "Enter a stop name on one line, up to 120 characters."
            return
        }
        guard (1...1440).contains(stop.service) else {
            issue = "Allow between 1 and 1,440 minutes at this stop."
            return
        }
        guard stop.windows.allSatisfy({ $0.opens >= 0 && $0.opens < $0.closes && $0.closes <= 1440 }),
              stop.first.closes <= (stop.second?.opens ?? 1440) else {
            issue = "Use separate opening windows and close each after it opens."
            return
        }
        if let id = stop.taskID {
            guard let task = model.item(WorkItem.self, id: id), eligible(task), task.duration == stop.service else {
                issue = "Choose an available task again or unlink this stop."
                return
            }
        }
        save(stop)
        dismiss()
    }
}
