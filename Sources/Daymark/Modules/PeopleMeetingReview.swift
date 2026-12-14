import SwiftUI
import DaymarkCore

struct PeopleMeetingReview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let plan: PeopleMeetingPlan
    @State private var choices = [UUID: PersonRecord.Direction]()
    @State private var links = Set<UUID>()
    @State private var issue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PeopleAvatar(person: plan.person, side: 41)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Review meeting actions").font(.title3.weight(.semibold))
                    Text(plan.person.name).lineLimit(1).help(plan.person.name)
                }
                Spacer()
                InfoTag("\(choices.count) selected", symbol: "checklist", color: .tide)
            }
            Label(plan.note.title, systemImage: "book").fontWeight(.medium)
                .lineLimit(1).help(plan.note.title).foregroundStyle(.mutedInk)
            PageScroll {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(plan.rows) { row in
                        VStack(alignment: .leading, spacing: 9) {
                            Text(row.action.title).fontWeight(.medium).lineLimit(row.status == .tooLong ? 3 : nil)
                                .fixedSize(horizontal: false, vertical: true).help(row.action.title)
                            if !row.action.owner.isEmpty || row.action.deadline != nil {
                                TagFlow {
                                    if !row.action.owner.isEmpty {
                                        InfoTag(row.action.owner, symbol: "person", color: .mutedInk, dense: true)
                                    }
                                    if let due = row.action.deadline {
                                        PeopleDate(date: due, today: Calendar.current.startOfDay(for: model.now), dense: true)
                                    }
                                }
                            }
                            switch row.status {
                            case .tracked:
                                InfoTag("Already recorded", symbol: "checkmark", color: .good, dense: true)
                            case .sameTitle:
                                InfoTag("Matches an open follow-up", symbol: "checklist", color: .amber, dense: true)
                            case .tooLong:
                                Text("Shorten this action to 240 characters or fewer in Library.").font(.callout).foregroundStyle(.amber)
                            case .available:
                                choice(row)
                                if model.enabled(.tasks), row.action.taskID != nil { taskLink(row) }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                    }
                }
            }.frame(height: 258)
            if issue.isEmpty {
                Text("People copies each selected title and deadline. The original meeting and tasks stay unchanged.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(issue).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("⌘↩ to add").font(.caption).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(choices.count == 1 ? "Add follow-up" : "Add follow-ups") { save() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .buttonStyle(.borderedProminent).disabled(choices.isEmpty || !model.enabled(.library))
            }
        }.padding(20).frame(width: 514).background(.canvas)
    }

    private func choice(_ row: PeopleMeetingPlan.Row) -> some View {
        Picker("What did you agree for \(row.action.title)?", selection: Binding(
            get: { choices[row.id] },
            set: { choice in
                choices[row.id] = choice
                if choice == nil { links.remove(row.id) }
                issue = ""
            }
        )) {
            Text("Skip").tag(PersonRecord.Direction?.none)
            ForEach(PersonRecord.Direction.allCases, id: \.self) { value in
                Text(value.label).tag(Optional(value))
            }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    @ViewBuilder private func taskLink(_ row: PeopleMeetingPlan.Row) -> some View {
        if row.alreadyLinked {
            Text("Task already linked here").font(.callout).foregroundStyle(.mutedInk)
        } else if let task = row.task {
            Toggle(isOn: Binding(get: { links.contains(row.id) }, set: { on in
                if on { links.insert(row.id) } else { links.remove(row.id) }
            })) {
                Text("Link task “\(task.title)”").lineLimit(2).help(task.title)
            }.disabled(choices[row.id] == nil)
        } else {
            Text("Linked task unavailable").font(.callout).foregroundStyle(.mutedInk)
        }
    }

    private func save() {
        guard model.enabled(.library) else { return }
        guard links.isEmpty || model.enabled(.tasks) else {
            issue = "Tasks is turned off. Reopen the review to add the follow-ups without links."
            return
        }
        do {
            try model.changePeople(choices.count == 1 ? "Follow-up added" : "Follow-ups added") {
                try $0.collect(plan, choices: choices, linking: links)
            }
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
