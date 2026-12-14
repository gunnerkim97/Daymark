import SwiftUI
import DaymarkCore

struct RoadmapDraft: Identifiable {
    let id = UUID()
    let row: RoadmapProject
    let original: RoadmapMilestone?
    let value: RoadmapMilestone

    init(_ row: RoadmapProject, original: RoadmapMilestone? = nil, day: Date? = nil) {
        self.row = row
        self.original = original
        var draft = original ?? RoadmapMilestone(title: "", day: row.today)
        if let day { draft.day = day }
        value = draft
    }
}

extension RoadmapIssue {
    var label: String {
        switch self {
        case .milestonePassed: return "Past target"
        case .taskUnavailable: return "Missing link"
        case .taskAfterMilestone: return "Task after target"
        case .taskUnscheduled: return "Task needs a day"
        case .deadlinePassed: return "Past deadline"
        case .planAfterDeadline: return "Plan after deadline"
        case .plannedDayPassed: return "Missed day"
        case .deadlineUnscheduled: return "Needs a day"
        }
    }

    var color: Color {
        switch self {
        case .deadlinePassed, .milestonePassed, .plannedDayPassed: return .coral
        default: return .amber
        }
    }
}

extension RoadmapProject {
    var color: Color { .project(project.tint) }
}

enum RoadmapDate {
    static func brief(_ date: Date, relativeTo now: Date, inline: Bool = false) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return inline ? "today" : "Today" }
        if Calendar.current.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

extension Workspace {
    func newProjectTask(_ id: UUID, day: Date? = nil) {
        guard enabled(.tasks) else { return }
        var task = WorkItem(title: "")
        task.projectID = id
        task.day = day
        modal = .task(task, isNew: true)
    }
}

/// Editing always stages a local copy. The preview uses precisely the task
/// snapshot that the service checks inside its write transaction.
struct RoadmapMilestoneEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var value: RoadmapMilestone
    @State private var deleting = false
    @State private var failure: String?
    @FocusState private var enteringTitle: Bool
    let draft: RoadmapDraft
    let saved: (RoadmapMilestone) -> Void

    init(_ draft: RoadmapDraft, saved: @escaping (RoadmapMilestone) -> Void = { _ in }) {
        self.draft = draft
        self.saved = saved
        _value = State(initialValue: draft.value)
    }

    private var row: RoadmapProject { draft.row }
    private var linked: WorkItem? { row.task(for: value) }
    private var needsLink: Bool { value.taskID != nil && linked == nil }
    private var isNew: Bool { draft.original == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(isNew ? "New milestone" : "Edit milestone").font(.title2.bold()).fixedSize()
                Spacer()
                InfoTag(row.project.name, symbol: "folder", color: row.color)
            }
            TextField("What marks this stage as finished?", text: $value.title)
                .accessibilityLabel("Milestone title").textFieldStyle(.roundedBorder)
                .controlSize(.large).focused($enteringTitle)
            HStack {
                DatePicker("Target day", selection: $value.day, displayedComponents: .date)
                    .datePickerStyle(.field)
                Spacer()
                Button("Today") { value.day = row.today }
                Button("Next week") {
                    if let day = Calendar.current.date(byAdding: .day, value: 7, to: row.today) { value.day = day }
                }
            }
            Picker("Linked task", selection: $value.taskID) {
                Text("None").tag(UUID?.none)
                if needsLink, let missing = value.taskID {
                    Text("Task unavailable").tag(Optional(missing))
                }
                if !row.tasks.isEmpty {
                    Divider()
                    ForEach(row.tasks) { task in
                        Text(String(task.title.prefix(80))).lineLimit(1).tag(Optional(task.id))
                    }
                }
            }.frame(maxWidth: .infinity).pickerStyle(.menu)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Preview", systemImage: "diamond").font(.headline).foregroundStyle(row.color)
                    Spacer()
                    if let previous = draft.original, !Calendar.current.isDate(previous.day, inSameDayAs: value.day) {
                        Text(previous.day, format: .dateTime.month(.abbreviated).day().year()).foregroundStyle(.mutedInk)
                        Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                    }
                    Text(value.day, format: .dateTime.month(.abbreviated).day().year()).fontWeight(.semibold)
                }.monospacedDigit()
                if let task = linked {
                    Text(task.title).lineLimit(2).help(task.title)
                    TagFlow {
                        if task.isDone {
                            InfoTag("Completed", symbol: "checkmark", color: .good)
                        } else if let day = task.day {
                            InfoTag("Planned \(RoadmapDate.brief(day, relativeTo: row.today, inline: true))", symbol: "calendar")
                        }
                        if let due = task.deadline {
                            InfoTag("Due \(RoadmapDate.brief(due, relativeTo: row.today, inline: true))", symbol: "flag", color: .amber)
                        }
                    }
                }
                if needsLink {
                    Label("The task left this project. Choose another task or select None.", systemImage: "link.badge.plus")
                        .foregroundStyle(.amber)
                } else if let issue = row.issue(for: value) {
                    Label(issue.label, systemImage: "exclamationmark.triangle").foregroundStyle(issue.color)
                }
                Text(linked == nil ? "Use the circle beside the milestone to mark it complete." :
                        "Task dates and completion stay unchanged.")
                    .foregroundStyle(.mutedInk).font(.callout)
            }.fixedSize(horizontal: false, vertical: true).panel(padding: 14)
            if let failure {
                Text(failure).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !isNew {
                    Button("Delete…", role: .destructive) { deleting = true }
                        .confirmationDialog("Remove this milestone? Linked tasks will stay in the project.", isPresented: $deleting) {
                            Button("Delete milestone", role: .destructive) { commit(removing: true) }
                        }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add milestone" : "Save changes") { commit(removing: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(value == draft.original || value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || needsLink)
            }
        }
        .padding(22).frame(width: 460)
        .onAppear { enteringTitle = isNew }
    }

    private func commit(removing: Bool) {
        do {
            let service = RoadmapService(database: model.db)
            if removing, let original = draft.original {
                try service.remove(original, from: row.project)
            } else {
                try service.save(value, in: row.project, replacing: draft.original, reviewedTask: linked)
            }
            model.reload()
            if !removing { saved(value) }
            dismiss()
            model.toast(removing ? "Milestone removed" : isNew ? "Milestone added" : "Milestone updated")
        } catch {
            failure = error.localizedDescription
        }
    }
}
