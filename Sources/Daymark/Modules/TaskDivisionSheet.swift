import SwiftUI
import DaymarkCore

struct TaskDivisionSheet: View {
    @EnvironmentObject private var model: Workspace
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.end) private var end = 1020
    @AppStorage(PlannerPreference.gap) private var gap = 0
    let original: WorkItem
    @State private var count: Int
    @State private var steps = false
    @State private var schedule = false
    @State private var day: Date
    @State private var span = 7
    @State private var names = [Int: String]()
    @State private var error: String?
    @State private var shownParts: [WorkItem] = []

    init(_ task: WorkItem) {
        original = task
        _day = State(initialValue: max(task.day ?? Date(), Date()))
        _count = State(initialValue: max(2, min(TaskDivision.limit, (task.duration + 44) / 45)))
    }

    private var upper: Int { max(2, min(TaskDivision.limit, original.duration)) }
    private var todo: [Step] { original.steps.filter { !$0.isDone } }
    private var total: Int { steps ? todo.count : count }
    private func title(_ index: Int) -> String {
        steps && todo.indices.contains(index) ? todo[index].title : original.title
    }
    private var titlesValid: Bool {
        names.values.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 16_384 }
    }
    private func build() throws -> TaskDivision {
        var spec = TaskDivisionRequest(count: total, byStep: steps)
        if titlesValid && !names.isEmpty { spec.names = (0..<total).map { names[$0] ?? title($0) } }
        if schedule {
            guard model.enabled(.planner) else { throw DaymarkError("Turn on Planner to find new openings.") }
            guard model.calendarConnection.ready(for: day, days: span) else { throw DaymarkError(model.calendarConnection.status) }
            let hours = PlannerPreference.hours(start: start, end: end)
            spec.plan = PlannerRequest(day: day, now: model.now, days: span, start: hours.lowerBound,
                                       end: hours.upperBound, gap: gap, workHours: model.weeklyHours)
        }
        return try TaskDivision.preview(original, request: spec, tasks: model.planningTasks)
    }

    var body: some View {
        let proposal = Result { try build() }
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Split into parts").font(.title2.bold())
                    Text(original.title).font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk).lineLimit(1)
                }
                Spacer()
                InfoTag(Display.minutes(original.duration) + " total", symbol: "timer", color: .iris)
            }
            options
            switch proposal {
            case .success(let preview):
                previewRows(preview)
            case .failure(let failure):
                VStack(spacing: 10) {
                    Label("Check the split", systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                    Text(failure.localizedDescription).multilineTextAlignment(.center)
                    if !names.isEmpty { Button("Reset titles") { names = [:] } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !titlesValid {
                Text("Give every part a title.").foregroundStyle(.coral)
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.coral).lineLimit(3)
            } else {
                Text(footnote).font(.callout).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                if !names.isEmpty { Button("Reset titles") { names = [:] }.buttonStyle(.link) }
                Spacer()
                Button("Cancel") { model.modal = nil }.keyboardShortcut(.cancelAction)
                Button("Split into \(total) parts", action: commit)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(!titlesValid || (try? proposal.get().ready) != true)
            }
        }.padding(21).frame(width: 568, height: 516)
            .onChange(of: (try? proposal.get().parts) ?? [], initial: true) { _, parts in shownParts = parts }
            .onChange(of: count) { _, new in names = names.filter { $0.key < new }; error = nil }
            .onChange(of: steps) { _, _ in names = [:]; error = nil }
            .onChange(of: day) { _, current in model.calendarConnection.load(around: current); error = nil }
            .onChange(of: schedule) { _, on in if on { model.calendarConnection.load(around: day) }; error = nil }
    }

    private var footnote: String {
        let first = schedule ? "New time blocks replace this task’s schedule." :
            (original.minute == nil ? "The planned day stays the same." : "The original time is divided in order.")
        return first + " Each part waits for the previous one. Notes and existing links stay on the final part."
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                if (2...upper).contains(todo.count) {
                    Picker("Split method", selection: $steps) {
                        Text("Equal time").tag(false)
                        Text("By step").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 222)
                } else {
                    Label("Equal time", systemImage: "rectangle.split.3x1").fontWeight(.medium)
                }
                Spacer()
                if steps {
                    Text("\(total) open steps").foregroundStyle(.mutedInk)
                } else {
                    Stepper("\(count) parts", value: $count, in: 2...upper).fixedSize()
                }
            }
            if model.enabled(.planner) {
                HStack(spacing: 6) {
                    Toggle("Find new openings", isOn: $schedule).toggleStyle(.checkbox)
                    Spacer()
                    if schedule {
                        DatePicker("From", selection: $day, displayedComponents: .date).fixedSize()
                        Picker("Search period", selection: $span) {
                            Text("1 day").tag(1)
                            Text("3 days").tag(3)
                            Text("7 days").tag(7)
                            Text("14 days").tag(14)
                        }.labelsHidden().fixedSize()
                    } else if let existing = original.day {
                        Text(existing.formatted(.dateTime.month(.abbreviated).day())).foregroundStyle(.mutedInk)
                        if let minute = original.minute { InfoTag(Display.time(minute), symbol: "clock", color: .tide) }
                    } else { InfoTag("Inbox", symbol: "tray", color: .mutedInk) }
                }.frame(height: 25)
            }
        }
    }

    private func previewRows(_ division: TaskDivision) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(division.parts) { part in
                    let missing = division.deferred.contains { part.id == $0.id }
                    RoundedRectangle(cornerRadius: 4).fill(missing ? Color.amber.opacity(0.55) : Color.iris.opacity(0.66))
                }
            }.frame(height: 7).accessibilityHidden(true)
            HStack {
                Text("In order").font(.system(size: 12, weight: .semibold)).foregroundStyle(.mutedInk)
                Spacer()
                if !division.ready {
                    InfoTag("\(division.deferred.count) need space", symbol: "calendar", color: .amber, dense: true)
                } else { Text("Click a title to edit").font(.caption).foregroundStyle(.mutedInk) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(division.parts.enumerated()), id: \.offset) { index, part in
                        let reason = division.deferred.first(where: { part.id == $0.id })?.reason
                        HStack(spacing: 10) {
                            Text("\(index + 1)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(.iris).frame(width: 23, height: 23)
                                .background(.iris.opacity(0.09), in: Circle())
                            VStack(alignment: .leading, spacing: 5) {
                                TextField("Part title", text: Binding(get: { names[index] ?? title(index) },
                                                                     set: { names[index] = $0 }), axis: .vertical)
                                    .lineLimit(1...2).fixedSize(horizontal: false, vertical: true)
                                    .help(names[index] ?? title(index))
                                    .textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
                                    .accessibilityLabel("Title of part \(index + 1)")
                                if let reason {
                                    Text(reason).lineLimit(2).font(.caption).foregroundStyle(.amber)
                                } else if let day = part.day {
                                    HStack(spacing: 8) {
                                        Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                        if let minute = part.minute { Text(Display.time(minute)).monospacedDigit() }
                                    }.font(.caption).foregroundStyle(.mutedInk)
                                }
                            }
                            Spacer(minLength: 4)
                            InfoTag(Display.minutes(part.duration), symbol: "clock", color: .tide, dense: true)
                        }.padding(.horizontal, 12).padding(.vertical, 10).background(.paper, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private func commit() {
        guard titlesValid else { return }
        do {
            let proposal = try build()
            guard proposal.ready, proposal.parts == shownParts else {
                throw DaymarkError("The split changed. Review the titles and times again.")
            }
            try proposal.apply(in: model.db, calendarBlocks: model.calendarConnection.blocks)
            model.reload()
            model.modal = nil
            model.toast("Split into \(proposal.parts.count) parts") { [weak model] in
                model?.write { try proposal.undo(in: $0) }
            }
        } catch {
            model.tick()
            model.reload()
            self.error = error.localizedDescription
        }
    }
}
