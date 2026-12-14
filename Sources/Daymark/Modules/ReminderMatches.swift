import SwiftUI
import DaymarkCore

/// Compare with the immutable workspace snapshot used to compute the warning.
/// A later change requires another review before committing.
struct ReminderMatches: View {
    @EnvironmentObject private var model: Workspace
    let row: ReminderImport.Row

    var body: some View {
        let copied = row.match == .copied
        let count = row.existing.count
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(copied ? "Earlier copy" : "Same title in Tasks").font(.title3.weight(.semibold))
                Spacer()
                InfoTag(count == 1 ? "1 task" : "\(count) tasks", symbol: "checklist", color: .brand)
            }
            if model.enabled(.tasks) {
                Text(copied
                     ? "You already copied this reminder. Daymark keeps any changes you made here."
                     : "Check the existing tasks before adding a separate copy. They will stay unchanged.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(row.existing) { task in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(task.title).fontWeight(.medium).lineLimit(3).help(task.title)
                                TagFlow {
                                    InfoTag(task.done ? "Done" : "Open", symbol: task.done ? "checkmark.circle" : "circle",
                                            color: task.done ? .good : .mutedInk, dense: true)
                                    if model.enabled(.projects), let id = task.projectID, let project = model.item(Project.self, id: id) {
                                        InfoTag(project.name, symbol: "folder", color: .project(project.tint), dense: true)
                                    }
                                    if let day = task.day {
                                        InfoTag(day.formatted(date: .abbreviated, time: .omitted), symbol: "calendar", dense: true)
                                        if let minute = task.minute {
                                            InfoTag(Display.time(minute), symbol: "clock", color: .mutedInk, dense: true)
                                        }
                                    } else if !task.done {
                                        InfoTag("Inbox", symbol: "tray", color: .mutedInk, dense: true)
                                    }
                                    if let deadline = task.deadline {
                                        InfoTag("Due " + deadline.formatted(date: .abbreviated, time: .omitted),
                                                symbol: "flag", color: .iris, dense: true)
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                        }
                    }.padding(2)
                }.frame(height: min(265, 105 * CGFloat(count)))
            }
        }.padding(16).frame(width: 360).background(.canvas)
    }
}
