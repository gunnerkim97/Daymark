import SwiftUI

enum ScheduleStyle {
    static let colors = ["teal", "blue", "green", "orange", "purple", "red"]
    static let priorities = ["None", "Low", "Medium", "High"]

    static func color(_ tint: String) -> Color {
        switch tint {
        case "teal": .teal
        case "green": .green
        case "orange": .orange
        case "purple": .purple
        case "red": .red
        default: .accentColor
        }
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let extra = minutes % 60
        return extra == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(extra) min"
    }

    static func time(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

/// Keep the original value even when a planner action opens a pre-filled draft.
struct ScheduleDraft: Identifiable {
    var id: UUID { task.id }
    let task: WorkItem
    let isNew: Bool
    let day: Date?

    init(_ task: WorkItem, on day: Date? = nil) {
        self.task = task
        self.day = day
        isNew = false
    }

    init(day: Date? = nil, project: UUID? = nil) {
        var item = WorkItem(title: "")
        item.day = day
        item.projectID = project
        task = item
        self.day = day
        isNew = true
    }

    var editor: some View { PocketTaskEditor(task: task, isNew: isNew, scheduledFor: day) }
}

struct ScheduleTaskRow: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let task: WorkItem
    var project: Project?
    var block: PlannerBlock?
    var showDay = true
    var scheduleOn: Date?
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button { store.toggle(task) } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(task.isDone ? Color.teal : Color.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel((task.isDone ? "Reopen " : "Complete ") + task.title)
            Button(action: edit) {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                         : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    if let block { timeColumn(block) }
                    VStack(alignment: .leading, spacing: 4) {
                        heading
                        metadata.font(.caption).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44).contentShape(Rectangle()).multilineTextAlignment(.leading)
            }
            .accessibilityIdentifier("task.edit")
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 14))
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(task.title).fontWeight(.medium).strikethrough(task.isDone)
                .foregroundStyle(task.isDone ? Color.secondary : Color.primary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let day = scheduleOn {
                Image(systemName: "calendar.badge.plus").foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Schedule for \(day.formatted(date: .abbreviated, time: .omitted))")
            }
            if task.priority > 0 && !task.isDone {
                Image(systemName: "flag.fill").font(.caption)
                    .foregroundStyle(task.priority == 3 ? Color.red : Color.orange)
                    .accessibilityLabel(ScheduleStyle.priorities[min(task.priority, 3)] + " priority")
            }
        }
    }

    private func timeColumn(_ block: PlannerBlock) -> some View {
        HStack(spacing: 9) {
            let start = Text(ScheduleStyle.time(block.start)).fontWeight(.semibold)
            let end = Text(ScheduleStyle.time(block.end)).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                if typeSize.isAccessibilitySize {
                    HStack(spacing: 6) { start; Image(systemName: "arrow.right"); end }.fixedSize()
                }
                VStack(alignment: .trailing, spacing: 5) { start; end }.fixedSize()
            }
            .font(.subheadline).monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(ScheduleStyle.time(block.start)) to \(ScheduleStyle.time(block.end))")
            if !typeSize.isAccessibilitySize {
                Capsule()
                    .fill(block.hasConflict || block.isLate ? Color.orange : ScheduleStyle.color(project?.tint ?? "blue"))
                    .frame(width: 3, height: 40).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var metadata: some View {
        if project != nil || !task.steps.isEmpty {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                     : AnyLayout(HStackLayout(spacing: 6))
            layout {
                if let project {
                    Label(project.name, systemImage: "folder.fill").foregroundStyle(ScheduleStyle.color(project.tint))
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if !task.steps.isEmpty {
                    let done = task.steps.filter(\.isDone).count
                    HStack(spacing: 4) {
                        Image(systemName: "checklist")
                        Text("\(done)/\(task.steps.count)")
                    }.foregroundStyle(.secondary).fixedSize()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(done) of \(task.steps.count) steps complete")
                }
            }
        }
        if let block {
            if block.continuesFromYesterday { Label("From yesterday", systemImage: "arrow.backward").foregroundStyle(.secondary) }
            if block.continuesTomorrow { Label("Into tomorrow", systemImage: "arrow.forward").foregroundStyle(.secondary) }
            if block.hasConflict { Label("Overlap", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            if block.isLate { Label("After deadline", systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange) }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { plannedTime.fixedSize(); Spacer(minLength: 0); duration.fixedSize() }
                VStack(alignment: .leading, spacing: 4) { plannedTime; duration }
            }
        }
        if !task.isDone && task.progress != .todo {
            Label(task.progress.label, systemImage: task.progress == .hold ? "pause.fill" : "play.fill")
                .foregroundStyle(.tint)
        }
        if let deadline = task.deadline, !task.isDone {
            Label("Due \(deadline.formatted(.dateTime.month(.abbreviated).day()))", systemImage: "calendar.badge.clock")
                .foregroundStyle(deadline < Calendar.current.startOfDay(for: store.now) ? Color.red : Color.secondary)
        }
    }

    @ViewBuilder private var plannedTime: some View {
        if showDay, let day = task.day {
            HStack(spacing: 6) {
                Image(systemName: "calendar").accessibilityHidden(true)
                Text(day.formatted(.dateTime.month(.abbreviated).day())).lineLimit(1)
                if let minute = task.minute { Text(ScheduleStyle.time(minute)).fontWeight(.semibold) }
            }
            .foregroundStyle(.secondary)
        }
    }

    private var duration: some View {
        Text(ScheduleStyle.duration(task.duration)).fontWeight(.medium)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
            .accessibilityLabel("Duration \(ScheduleStyle.duration(task.duration))")
    }
}

struct PocketTasks: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var filter = Filter.open
    @State private var search = ""
    @State private var projectID: UUID?
    @State private var draft: ScheduleDraft?
    @State private var quickAdd = false
    @State private var shortlist = false

    private enum Filter: String, CaseIterable {
        case open = "Open", today = "Today", inbox = "Inbox", done = "Done"

        func includes(_ task: WorkItem, now: Date) -> Bool {
            switch self {
            case .open: !task.isDone
            case .today: !task.isDone && task.belongs(to: now)
            case .inbox: !task.isDone && task.day == nil
            case .done: task.isDone
            }
        }
    }

    private func counters(_ items: [WorkItem]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: typeSize >= .xxLarge ? 2 : 4)
        return LazyVGrid(columns: columns, spacing: 7) {
            ForEach(Filter.allCases, id: \.self) { scope in
                let count = items.lazy.filter { scope.includes($0, now: store.now) }.count
                let selected = scope == filter
                Button { filter = scope } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(count, format: .number).font(.system(.title2, design: .rounded, weight: .bold))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                        Text(scope.rawValue).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(selected ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 15))
                }
                .buttonStyle(.plain).accessibilityLabel("\(scope.rawValue), \(count)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }

    private func addTask() {
        let day = filter == .today ? Calendar.current.startOfDay(for: store.now) : nil
        draft = ScheduleDraft(day: day, project: projectID)
    }

    var body: some View {
        let projects = Dictionary(uniqueKeysWithValues: store.projects.map { ($0.id, $0) })
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = store.tasks.filter { item in
            guard projectID == nil || item.projectID == projectID else { return false }
            return query.isEmpty || item.title.localizedCaseInsensitiveContains(query) ||
                item.notes.localizedCaseInsensitiveContains(query) || item.tags.contains { $0.localizedCaseInsensitiveContains(query) } ||
                item.steps.contains { $0.title.localizedCaseInsensitiveContains(query) }
        }
        let visible = items.filter { filter.includes($0, now: store.now) }.sorted { a, b in
            if filter == .done { return (a.completedAt ?? .distantPast) > (b.completedAt ?? .distantPast) }
            return WorkItem.plannedOrder(a, b)
        }
        List {
            counters(items)
            if !store.prerequisiteLoop.isEmpty {
                Section {
                    ForEach(store.prerequisiteLoop) { task in
                        Button(task.title) { draft = ScheduleDraft(task) }
                    }
                } header: { Text("Prerequisite loop") } footer: {
                    Text("These tasks wait on each other. Edit one and remove a prerequisite.")
                }
            }
            if let id = projectID {
                Button { projectID = nil } label: {
                    Label(projects[id]?.name ?? "Clear project filter", systemImage: "xmark.circle.fill")
                }
            }
            if visible.isEmpty {
                ContentUnavailableView {
                    Label("No matching tasks", systemImage: "checkmark.circle")
                } description: {
                    Text(query.isEmpty ? "Add a task or choose another list." : "Try another title, step or tag.")
                } actions: {
                    if query.isEmpty { Button("New task", action: addTask).buttonStyle(.bordered) }
                    else { Button("Clear search") { search = "" } }
                }
            } else {
                Section(filter.rawValue) {
                    ForEach(visible) { item in
                        ScheduleTaskRow(task: item, project: item.projectID.flatMap { projects[$0] }) {
                            draft = ScheduleDraft(item)
                        }
                    }
                }
            }
        }
        .navigationTitle("Tasks").searchable(text: $search, prompt: "Tasks, steps and tags")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Shortlist", systemImage: "rectangle.split.2x1") { shortlist = true }
                    .accessibilityIdentifier("shortlist.open")
                    .accessibilityHint("Choose a few tasks by comparing two at a time.")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !store.projects.isEmpty {
                    Menu {
                        Picker("Project", selection: $projectID) {
                            Text("All projects").tag(UUID?.none)
                            ForEach(store.projects) { item in Text(item.name).tag(Optional(item.id)) }
                        }
                    } label: {
                        Label("Filter by project", systemImage: projectID == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
                Button("Quick add", systemImage: "bolt.fill") { quickAdd = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .accessibilityIdentifier("quickAdd.open")
                    .accessibilityHint("Preview English and Korean shortcuts")
                Button("New task", systemImage: "plus", action: addTask)
            }
        }
        .sheet(item: $draft) { $0.editor }
        .sheet(isPresented: $shortlist) { PocketShortlist(tasks: visible) }
        .sheet(isPresented: $quickAdd) {
            PocketQuickAdd(today: filter == .today, projectID: projectID) { saved in
                // Keep the saved task in view even if its shortcuts changed the destination.
                if !filter.includes(saved, now: store.now) { filter = .open }
                if projectID != saved.projectID { projectID = nil }
                search = ""
            }
        }
    }
}
