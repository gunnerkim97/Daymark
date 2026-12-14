import SwiftUI
import DaymarkCore

/// Selection belongs to the review. Switching the destination alone leaves it
/// intact. A changed candidate is cleared before returning to the user.
struct MeetingReview: View {
    @EnvironmentObject private var model: Workspace
    let plan: MeetingPlan
    let issue: String?
    let busy: Bool
    let back: () -> Void
    let chooseProject: (UUID?) -> Void
    let apply: (Set<UUID>, Set<UUID>) -> Void
    @State private var creating: Set<UUID>
    @State private var attaching = Set<UUID>()

    init(plan: MeetingPlan, issue: String?, busy: Bool, back: @escaping () -> Void,
         chooseProject: @escaping (UUID?) -> Void, apply: @escaping (Set<UUID>, Set<UUID>) -> Void) {
        self.plan = plan
        self.issue = issue
        self.busy = busy
        self.back = back
        self.chooseProject = chooseProject
        self.apply = apply
        _creating = State(initialValue: Set(plan.rows.filter(\.suggested).map(\.id)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Review tasks").font(.system(size: 19, weight: .semibold))
                Spacer()
                InfoTag("\(creating.count) new", color: .brand)
                if !attaching.isEmpty { InfoTag("\(attaching.count) existing", symbol: "link", color: .tide) }
                let skipped = plan.rows.count - creating.count - attaching.count
                if skipped > 0 { InfoTag("\(skipped) skipped", color: .mutedInk) }
            }
            HStack {
                Text("New tasks").fontWeight(.medium)
                InfoTag("Inbox", symbol: "tray", color: .brand, dense: true)
                InfoTag("30 min each", symbol: "timer", color: .mutedInk, dense: true)
                Spacer()
                if model.enabled(.projects) {
                    Picker("Project", selection: Binding(get: { plan.project?.id }, set: chooseProject)) {
                        Text("No project").tag(UUID?.none)
                        ForEach(model.projects.filter { !$0.archived }) { project in
                            Text(project.name).tag(Optional(project.id))
                        }
                    }.frame(maxWidth: 230, alignment: .trailing).help("Only new tasks will be filed in this project.")
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(plan.rows) { row in card(row) }
                }.padding(1)
            }.scrollIndicators(.never).frame(maxWidth: .infinity, maxHeight: .infinity)
            if let issue { MeetingIssue(text: issue) }
            else {
                Text("Skipped actions stay in the note. Linking an existing task keeps its details and dates.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Edit meeting", systemImage: "chevron.left", action: back)
                    .buttonStyle(.plain).foregroundStyle(.brand).keyboardShortcut(.cancelAction)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if creating.isEmpty && attaching.isEmpty {
                    Button("Select new") {
                        creating = Set(plan.rows.filter(\.suggested).map(\.id))
                    }.disabled(!plan.rows.contains(where: \.suggested))
                } else {
                    Button("Clear") { creating = []; attaching = [] }
                }
                Button("Save and link") { apply(creating, attaching) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled((creating.isEmpty && attaching.isEmpty) || !model.enabled(.tasks))
                    .help("Save the meeting and link selected tasks (⌘Return)")
            }.frame(height: 28)
        }.onChange(of: plan.rows) { old, fresh in
            let unchanged = Set(zip(old, fresh).filter { $0 == $1 }.map { $0.1.id })
            creating.formIntersection(unchanged)
            attaching.formIntersection(unchanged)
        }
    }

    private func card(_ row: MeetingPlan.Row) -> some View {
        let isNew = creating.contains(row.id)
        let linked = attaching.contains(row.id)
        let action = row.action
        let selected = isNew || linked
        let tint: Color = isNew ? .brand : linked ? .tide : .mutedInk
        return HStack(alignment: .top, spacing: 10) {
            Toggle("Include " + action.title, isOn: Binding(get: { selected }, set: { value in
                attaching.remove(row.id)
                if value { creating.insert(row.id) } else { creating.remove(row.id) }
            })).labelsHidden().toggleStyle(.checkbox)
                .help("Include this action as a new task")
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(action.title).font(.system(size: 14, weight: .semibold)).lineLimit(2).help(action.title)
                    Spacer()
                    Text(isNew ? "Add new" : (linked ? "Link" : "Skip"))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(tint)
                }
                if !action.owner.isEmpty || action.deadline != nil {
                    MeetingActionTags(action: action)
                }
                if let match = row.uniqueMatch {
                    matchChoice(row, task: match, using: linked)
                } else if row.matches > 0 {
                    InfoTag(row.matches == 1 ? "Already linked in this meeting" : "\(row.matches) tasks with this name",
                            symbol: "exclamationmark.triangle", color: .amber)
                } else if row.repeated {
                    InfoTag("Repeated action", symbol: "doc.on.doc", color: .amber)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(selected ? tint.opacity(0.5) : .clear))
    }

    private func matchChoice(_ row: MeetingPlan.Row, task: WorkItem, using: Bool) -> some View {
        let project = task.projectID.flatMap { model.item(Project.self, id: $0) }
        let taken = plan.rows.contains { $0.id != row.id && $0.uniqueMatch?.id == task.id && attaching.contains($0.id) }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                InfoTag(taken ? "Already selected" : "Existing task with this title", symbol: "link", color: .amber, dense: true)
                Spacer()
                Button(using ? "Create a separate task" : "Link existing task") {
                    if using {
                        attaching.remove(row.id)
                        creating.insert(row.id)
                    } else {
                        creating.remove(row.id)
                        attaching.insert(row.id)
                    }
                }.buttonStyle(.plain).foregroundStyle(.brand).disabled(taken)
            }
            TagFlow {
                InfoTag(project?.name ?? "No project", symbol: "folder", color: .mutedInk, dense: true)
                InfoTag(task.day?.formatted(date: .abbreviated, time: .omitted) ?? "Inbox", symbol: "calendar", color: .mutedInk, dense: true)
                if let due = task.deadline {
                    InfoTag("Due " + due.formatted(date: .abbreviated, time: .omitted), symbol: "flag", color: .mutedInk, dense: true)
                }
            }
        }
    }
}

struct MeetingActionTags: View {
    let action: MeetingAction
    var body: some View {
        TagFlow {
            if !action.owner.isEmpty { InfoTag(action.owner, symbol: "person", color: .iris, dense: true) }
            if let date = action.deadline {
                InfoTag("Due " + date.formatted(date: .abbreviated, time: .omitted), symbol: "flag", color: .tide, dense: true)
            }
        }
    }
}
