import DaymarkCore
import SwiftUI

/// The same field-by-field comparison is shown in the inbox, the
/// confirmation sheet and the permanent receipt. Never reconstruct it from
/// the latest record. That record might already have changed.
struct ProposalDiff: View {
    let value: ChangeProposal
    let row: ChangeProposal.Row
    var reversing = false

    var body: some View {
        if let note = row.note {
            VStack(alignment: .leading, spacing: 6) {
                if !note.excerpt.isEmpty {
                    Text("End of original note").font(.caption.weight(.medium)).foregroundStyle(.mutedInk)
                    Text(verbatim: note.excerpt).font(.callout).foregroundStyle(.mutedInk).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Label(reversing ? "Remove this paragraph" : "Append as a new paragraph",
                          systemImage: reversing ? "minus" : "plus")
                        .font(.caption.weight(.semibold)).foregroundStyle(reversing ? Color.coral : .good)
                    Text(verbatim: note.addition).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background((reversing ? Color.coral : .good).opacity(0.085), in: RoundedRectangle(cornerRadius: 8))
            }
        } else if let task = row.after {
            if let old = row.before {
                if let day = task.day, old.day == day {
                    InfoTag(date(day), symbol: "calendar", color: .mutedInk, dense: true)
                }
                changed(from: reversing ? task : old, to: reversing ? old : task)
            } else {
                newTask(task)
            }
        }
    }

    private typealias State = ChangeProposal.TaskState

    private func date(_ day: Date?) -> String {
        day?.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()) ?? "Unscheduled"
    }
    private func priority(_ level: Int) -> String { ["None", "Low", "Medium", "High"][min(3, max(0, level))] }
    private func linked(_ id: UUID) -> String {
        if let local = value.rows.first(where: { $0.recordID == id && ($0.isCreation || row.requires.contains($0.key)) }) {
            return "\(value.number(local.key)). \(local.title)"
        }
        return value.name(of: id, in: row)
    }

    private func newTask(_ task: State) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TagFlow(gap: 5) {
                InfoTag(date(task.day), symbol: "calendar", color: .brand)
                if let start = task.minute { InfoTag(Display.time(start), symbol: "clock", color: .brand) }
                InfoTag(Display.minutes(task.duration), symbol: "timer", color: .mutedInk)
                if let due = task.deadline { InfoTag("Due " + date(due), symbol: "flag", color: .amber) }
                if task.priority > 0 {
                    InfoTag(priority(task.priority) + " priority", symbol: "flag.fill",
                            color: task.priority == 3 ? .coral : .amber)
                }
            }
            if let project = task.projectID {
                detail("Project", value: linked(project), symbol: "folder")
            }
            ForEach(task.waitsFor, id: \.self) { id in
                detail("Waits for", value: linked(id), symbol: "arrow.turn.down.right")
            }
            if !task.tags.isEmpty { tags(task.tags) }
        }
    }

    private func detail(_ label: String, value: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(.mutedInk).frame(width: 15)
            Text(verbatim: label).foregroundStyle(.mutedInk).fixedSize()
            Text(verbatim: value).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.font(.callout)
    }

    private func tags(_ labels: [String]) -> some View {
        TagFlow(gap: 5) {
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Text(verbatim: label).font(.callout.weight(.medium))
                    .foregroundStyle(.iris).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.iris.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private struct Field: Identifiable {
        let id: String
        let old: [String]
        let new: [String]
        init(_ label: String, _ before: String, _ after: String) {
            id = label
            old = [before]
            new = [after]
        }
        init(_ label: String, _ before: [String], _ after: [String]) {
            id = label
            old = before
            new = after
        }
    }

    private func fields(_ old: State, _ new: State) -> [Field] {
        var result = [Field]()
        if old.title != new.title { result.append(Field("Title", old.title, new.title)) }
        if old.day != new.day { result.append(Field("Day", date(old.day), date(new.day))) }
        if old.minute != new.minute {
            result.append(Field("Start", old.minute.map(Display.time) ?? "No time", new.minute.map(Display.time) ?? "No time"))
        }
        if old.duration != new.duration {
            result.append(Field("Duration", Display.minutes(old.duration), Display.minutes(new.duration)))
        }
        if old.deadline != new.deadline {
            result.append(Field("Deadline", old.deadline == nil ? "None" : date(old.deadline),
                                new.deadline == nil ? "None" : date(new.deadline)))
        }
        if old.priority != new.priority { result.append(Field("Priority", priority(old.priority), priority(new.priority))) }
        if old.projectID != new.projectID {
            var before = old.projectID.map(linked) ?? "No project"
            var after = new.projectID.map(linked) ?? "No project"
            if before == after, let a = old.projectID, let b = new.projectID {
                before += " (\(a.uuidString.prefix(8)))"
                after += " (\(b.uuidString.prefix(8)))"
            }
            result.append(Field("Project", before, after))
        }
        if old.waitsFor != new.waitsFor { result.append(Field("Waits for", old.waitsFor.map(linked), new.waitsFor.map(linked))) }
        if old.tags != new.tags { result.append(Field("Tags", old.tags, new.tags)) }
        return result
    }

    private func changed(from old: State, to new: State) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 7, verticalSpacing: 5) {
            GridRow {
                Text("Field").foregroundStyle(.mutedInk)
                Text(reversing ? "Approved" : "Before").foregroundStyle(.mutedInk)
                Color.clear.frame(width: 12, height: 1)
                Text(reversing ? "Restore" : "After").foregroundStyle(.good)
            }.font(.caption.weight(.semibold)).accessibilityHidden(true)
            ForEach(fields(old, new)) { field in
                GridRow(alignment: .firstTextBaseline) {
                    Text(verbatim: field.id).font(.callout).foregroundStyle(.mutedInk).fixedSize()
                    fieldValue(field.old, emphasized: false, labels: field.id == "Tags")
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.mutedInk)
                    fieldValue(field.new, emphasized: true, labels: field.id == "Tags")
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(field.id)
                .accessibilityValue("From \(field.old.joined(separator: ", ")) to \(field.new.joined(separator: ", "))")
            }
        }
    }

    private func fieldValue(_ strings: [String], emphasized: Bool, labels: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if labels && !strings.isEmpty {
                tags(strings)
            } else {
                ForEach(Array((strings.isEmpty ? ["None"] : strings).enumerated()), id: \.offset) { _, text in
                    Text(verbatim: text).fontWeight(emphasized ? .medium : .regular)
                        .monospacedDigit().textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5).padding(.horizontal, 8)
        .background(emphasized ? Color.good.opacity(0.095) : .wash, in: RoundedRectangle(cornerRadius: 6))
    }
}
