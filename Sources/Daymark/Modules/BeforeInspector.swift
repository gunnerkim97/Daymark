import DaymarkCore
import SwiftUI

/// A read-only trial. Use the same authorized matches as the rule page.
/// This deliberately has no access to the rule editor or the response service.
struct BeforeInspector: View {
    @EnvironmentObject private var model: Workspace
    let topic: BeforeTopic
    @State private var query = ""
    @State private var chosen: WorkItem?

    init(topic: BeforeTopic, initial: WorkItem? = nil) {
        self.topic = topic
        _chosen = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Test a task").font(.system(size: 18, weight: .semibold))
                BeforeCause(rule: topic.rule, project: topic.projectName)
                Text("See whether this rule will appear. Testing leaves your tasks and checks unchanged.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
            if let chosen {
                comparison(chosen)
            } else {
                BeforePicker(query: $query, offersCreation: false) { chosen = $0 }
            }
        }
    }

    private func comparison(_ task: WorkItem) -> some View {
        let probe = topic.test(task)
        let actual = task.projectID.flatMap { model.item(Project.self, id: $0)?.name }
        let sameName = actual != nil && actual == topic.projectName && task.projectID != topic.rule.projectID
        let tags = BeforeCondition.tags(for: task)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: task.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Change task") { chosen = nil; query = "" }
            }
            Divider()
            result("Project", value: actual ?? "No project", passes: task.projectID == topic.rule.projectID)
            if sameName {
                Text("These projects have the same name. The rule belongs to a different project.")
                    .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
            switch topic.rule.condition {
            case .project:
                result("Task scope", value: "All open tasks in this project", passes: !task.isDone)
            case .tag:
                result("Exact tag", value: tags.isEmpty ? "No tags" : "", tags: tags,
                       passes: topic.rule.condition.matches(task))
            case .task(let id):
                result("Occurrence", value: id == task.id ? "Original task" : "Another task",
                       passes: topic.rule.condition.matches(task))
            }
            if topic.rule.fromMemory && topic.rule.matches(task) {
                let eligible = probe != .outsideMemory && probe != .unavailable
                result("Memory", value: eligible ? "Eligible task and source" : "Access unavailable", passes: eligible)
            }
            Divider()
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(status(probe)).font(.headline).foregroundStyle(probe == .pending ? Color.beforeInk : .ink)
                    Text(explanation(probe)).font(.callout).foregroundStyle(.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if topic.matches.contains(where: { $0.task == task }) {
                    Button("Open checks") { model.go(.before, id: task.id) }.fixedSize()
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func result(_ label: String, value: String, tags: [String] = [], passes: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.callout).foregroundStyle(.mutedInk).frame(width: 78, alignment: .leading)
            if tags.isEmpty {
                Text(verbatim: value).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TagFlow {
                    ForEach(tags, id: \.self) { tag in
                        InfoTag("#" + tag, color: topic.rule.condition == .tag(tag) ? .beforeInk : .mutedInk)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 5) {
                Image(systemName: passes ? "checkmark.circle" : "minus.circle")
                    .frame(width: 16).accessibilityHidden(true)
                Text(passes ? "Match" : "No match").frame(width: 61, alignment: .trailing)
            }.font(.callout.weight(.medium)).foregroundStyle(passes ? Color.beforeInk : .mutedInk)
                .fixedSize().frame(width: 90, alignment: .trailing)
        }.accessibilityElement(children: .combine)
    }

    private func status(_ result: BeforeProbe) -> String {
        switch result {
        case .pending: topic.rule.moment == .focus ? "Ready before Focus" : "Ready before an agent request"
        case .responded(let action): action.name
        case .otherProject, .otherTag, .otherTask: "This rule won’t appear"
        case .outsideMemory: "No linked advice"
        case .completed: "Task complete"
        case .unavailable: "Check unavailable"
        }
    }

    private func explanation(_ result: BeforeProbe) -> String {
        switch result {
        case .pending:
            topic.rule.moment == .focus ? "Select this task in Focus before starting the timer." :
                "Attach this task in Agents when preparing a new request. The check stays local."
        case .responded: "You already made a choice here. Open this task’s checks to show the reminder again."
        case .otherProject:
            topic.rule.projectID == nil ? "Only tasks without a project match this rule." :
                "This rule matches only its original project. Renaming a project keeps its rules."
        case .otherTag: "Use the entire tag shown above. Words in the title and longer tags do not count."
        case .otherTask: "A rule for one occurrence stays with that task. Repeats have separate identities."
        case .outsideMemory: "The task is outside the available Memory sources. A personal check can work here."
        case .completed: "Only open tasks receive checks."
        case .unavailable: "Review the rule and its current sources before trying again."
        }
    }
}
