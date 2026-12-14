import SwiftUI
import DaymarkCore

struct BriefTaskMenu: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem

    var body: some View {
        Menu {
            day(model.now, label: "Today")
            day(Planner().addingDays(1, to: model.now), label: "Tomorrow")
            Divider()
            Button("Open today’s briefing") { model.go(.briefing) }
        } label: {
            Label("Daily priorities", systemImage: "sunrise")
        }
    }

    @ViewBuilder private func day(_ day: Date, label: String) -> some View {
        let key = BriefPlan(day: day)
        let current = model.item(BriefPlan.self, id: key.id) ?? key
        if current.taskIDs.contains(task.id) {
            Button("Remove from " + label.lowercased(), systemImage: "minus") {
                var draft = current
                draft.taskIDs.removeAll { $0 == task.id }
                model.updateBrief(current, proposal: draft, message: "Removed from " + label.lowercased() + "’s priorities")
            }
        } else if current.taskIDs.count < BriefPlan.taskLimit {
            Button("Add for " + label.lowercased(), systemImage: "plus") {
                var draft = current
                draft.taskIDs.append(task.id)
                model.updateBrief(current, proposal: draft, message: "Added to " + label.lowercased() + "’s priorities")
            }
        } else {
            Menu("Replace a priority for " + label.lowercased()) {
                ForEach(Array(current.taskIDs.enumerated()), id: \.element) { index, id in
                    let title = model.dependencies.items[id]?.title ?? "Unavailable task"
                    Button("\(index + 1). " + String(title.prefix(72))) {
                        var draft = current
                        draft.taskIDs[index] = task.id
                        model.updateBrief(current, proposal: draft, message: "Priority replaced")
                    }
                }
            }
        }
    }
}
