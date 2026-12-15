import SwiftUI

/// The same minute-precision engine as the Mac time picker. A phone only
/// knows the timed Daymark tasks stored here and the hours chosen below.
struct PocketFindTime: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var hours: Hours
    @State private var gap = 0
    @State private var selected: UUID?
    @State private var review: PocketTimeChoice?
    @State private var draft: ScheduleDraft?
    let booked: (Date) -> Void

    private enum Hours: String, CaseIterable {
        case daytime = "09:00–17:00", morning = "06:00–12:00", afternoon = "12:00–18:00"
        case evening = "17:00–24:00", wholeDay = "00:00–24:00"

        var range: Range<Int> {
            switch self {
            case .daytime: 540..<1020
            case .morning: 360..<720
            case .afternoon: 720..<1080
            case .evening: 1020..<1440
            case .wholeDay: 0..<1440
            }
        }
    }

    init(day: Date, booked: @escaping (Date) -> Void) {
        let evening = Calendar.current.isDateInToday(day) && Planner().minute(of: Date()) >= 1020
        _day = State(initialValue: day)
        _hours = State(initialValue: evening ? .evening : .daytime)
        self.booked = booked
    }

    var body: some View {
        let projects = Dictionary(uniqueKeysWithValues: store.projects.map { ($0.id, $0) })
        let candidates = store.tasks.filter { task in
            PocketTimeChoice.eligible(task, on: day, project: task.projectID.flatMap { projects[$0] })
        }.sorted(by: Planner.order)
        let task = candidates.first(where: { $0.id == selected }) ?? candidates.first
        NavigationStack {
            List {
                Section {
                    DatePicker("Plan for", selection: $day, displayedComponents: .date)
                        .onChange(of: day) { _, date in day = Calendar.current.startOfDay(for: date) }
                    if let task {
                        NavigationLink {
                            TimeTaskPicker(tasks: candidates, projects: projects, current: task.id) {
                                selected = $0
                            }
                        } label: {
                            TimeTaskLabel(task: task, project: task.projectID.flatMap { projects[$0] })
                        }
                        .accessibilityHint("Choose an untimed task for this day or an Inbox task")
                    }
                }

                if day < Calendar.current.startOfDay(for: store.now) {
                    Section {
                        Text("This date has passed. Choose today or a later day.")
                        Button("Use today") { day = Calendar.current.startOfDay(for: Date()) }
                    }
                } else if let task {
                    controls
                    openings(for: task, project: task.projectID.flatMap { projects[$0] })
                } else {
                    ContentUnavailableView {
                        Label("No untimed tasks", systemImage: "calendar.badge.plus")
                    } description: {
                        Text("Choose another day or add an untimed task here. Tasks on hold and archived projects stay out of this list.")
                    } actions: {
                        Button("New task") { draft = ScheduleDraft(day: day) }.buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle("Find time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction).accessibilityIdentifier("planner-cancel-time")
                }
            }
            .sheet(item: $draft) { $0.editor }
            .navigationDestination(isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } })) {
                if let review { PocketTimeReview(choice: review, booked: booked) }
            }
        }
    }

    private var controls: some View {
        Section {
            Picker("Hours", selection: $hours) {
                ForEach(Hours.allCases, id: \.self) { Text($0.rawValue).monospacedDigit() }
            }
            Picker("Gap between tasks", selection: $gap) {
                Text("None").tag(0)
                ForEach([5, 10, 15, 30, 60], id: \.self) { Text(ScheduleStyle.duration($0)) }
            }
        } footer: {
            Text("Checks Daymark blocks on this device. Mac calendars and work hours are separate.")
        }
    }

    @ViewBuilder private func openings(for task: WorkItem, project: Project?) -> some View {
        let request = PlannerRequest(day: day, now: store.now, start: hours.range.lowerBound,
                                     end: hours.range.upperBound, gap: gap)
        if let report = try? TimeOptions(task: task, tasks: store.tasks, request: request),
           let result = report.days.first {
            if result.openings.isEmpty {
                Section("No opening") {
                    Text(report.problem ?? reason(result))
                    if hours != .wholeDay {
                        Button("Check the whole day") { hours = .wholeDay }
                    }
                }
            } else {
                Section {
                    ForEach(Array(result.openings.enumerated()), id: \.element.id) { index, opening in
                        Button {
                            review = PocketTimeChoice(task: task, project: project, request: request, opening: opening)
                        } label: {
                            TimeSuggestion(opening: opening, duration: task.duration)
                        }
                        .accessibilityIdentifier("planner-opening-\(index)")
                    }
                } header: {
                    Text("Suggested times")
                } footer: {
                    Text("Choose an opening to adjust the start and review the time before booking.")
                }
            }
        } else {
            Text("Check this task’s duration in Tasks and try again.")
        }
    }

    private func reason(_ result: TimeOptions.Day) -> String {
        switch result.status {
        case .tooShort: "The longest opening is \(ScheduleStyle.duration(result.longest)). Try different hours or a smaller gap."
        case .ended: "The selected hours have ended. Try a later time."
        case .booked, .off: "These hours are full. Try another time or reduce the gap."
        case .dependency: "Linked tasks leave too little time. Check their order in Tasks."
        case .pastDeadline: "This date is after the task’s deadline."
        case .pastRepeat: "This date is past the end of the repeat schedule."
        case .available: "Choose another opening."
        }
    }
}

private struct TimeTaskPicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let tasks: [WorkItem]
    let projects: [UUID: Project]
    let current: UUID
    let choose: (UUID) -> Void

    var body: some View {
        let visible = tasks.filter { task in
            query.isEmpty || task.title.localizedCaseInsensitiveContains(query) ||
                task.projectID.flatMap { projects[$0]?.name.localizedCaseInsensitiveContains(query) } == true
        }
        List(visible) { task in
            Button {
                choose(task.id)
                dismiss()
            } label: {
                HStack {
                    TimeTaskLabel(task: task, project: task.projectID.flatMap { projects[$0] })
                    if current == task.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(current == task.id ? .isSelected : [])
        }
        .overlay { if visible.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, prompt: "Task or project")
        .navigationTitle("Choose a task")
    }
}

struct TimeTaskLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let task: WorkItem
    let project: Project?

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 5) {
                Text(task.title).font(.headline).multilineTextAlignment(.leading)
                if task.projectID != nil {
                    Label(project?.name ?? "Unavailable project", systemImage: "folder")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let due = task.deadline {
                    Label("Due \(due.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar.badge.clock")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(task.day == nil ? "Inbox" : "Any time").font(.caption.weight(.medium)).foregroundStyle(.tint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(ScheduleStyle.duration(task.duration)).monospacedDigit().font(.subheadline.weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 4).background(.quaternary, in: Capsule()).fixedSize()
        }
        .frame(minHeight: 44).padding(.vertical, 4).contentShape(Rectangle())
    }
}

private struct TimeSuggestion: View {
    let opening: TimeOptions.Opening
    let duration: Int

    var body: some View {
        let start = ScheduleStyle.time(opening.suggested)
        let end = ScheduleStyle.time(opening.suggested + duration)
        let until = ScheduleStyle.time(opening.interval.upperBound)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(start) – \(end)").font(.headline)
                Text("Free until \(until)").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .monospacedDigit().padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(start) to \(end), free until \(until)")
        .accessibilityHint("Review this opening")
    }
}
