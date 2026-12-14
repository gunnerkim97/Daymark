import SwiftUI
import DaymarkCore

private struct PeopleForm<Fields: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let button: String
    let valid: Bool
    let save: () throws -> Void
    @ViewBuilder let fields: () -> Fields
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.weight(.semibold))
            fields()
            if !problem.isEmpty {
                Text(problem).font(.callout).foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("⌘S to save").font(.caption).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(button) {
                    do {
                        try save()
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }.keyboardShortcut("s").buttonStyle(.borderedProminent).disabled(!valid)
            }
        }.padding(22).frame(width: 505)
    }
}

private struct PeopleDateChoice: View {
    let title: String
    let base: Date
    @Binding var date: Date?

    var body: some View {
        HStack(spacing: 10) {
            Toggle(title, isOn: Binding(get: { date != nil }, set: { include in
                date = include ? Calendar.current.startOfDay(for: base) : nil
            }))
            Spacer(minLength: 0)
            if date != nil {
                Button("Tomorrow") { date = Planner().addingDays(1, to: Calendar.current.startOfDay(for: base)) }
                    .controlSize(.small)
                Button("In a week") { date = Planner().addingDays(7, to: Calendar.current.startOfDay(for: base)) }
                    .controlSize(.small)
                DatePicker(title, selection: Binding(get: { date ?? base }, set: {
                    date = Calendar.current.startOfDay(for: $0)
                }), displayedComponents: .date).labelsHidden()
            }
        }.frame(height: 24)
    }
}

private struct PeopleNotes: View {
    let title: String
    @Binding var value: String
    let limit: Int
    var height: CGFloat = 71

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                Text("\(value.count) / \(limit)").font(.caption).monospacedDigit()
                    .foregroundStyle(value.count > limit ? Color.coral : .mutedInk)
            }
            TextEditor(text: $value).font(.body).scrollContentBackground(.hidden).padding(6)
                .frame(height: height).background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.line))
                .accessibilityLabel(title)
        }
    }
}

struct PersonEditor: View {
    @EnvironmentObject private var model: Workspace
    let original: PersonRecord?
    let saved: (UUID) -> Void
    @State private var value: PersonRecord
    @State private var interval: String
    @FocusState private var nameFocused: Bool

    init(original: PersonRecord?, saved: @escaping (UUID) -> Void) {
        self.original = original
        self.saved = saved
        _value = State(initialValue: original ?? PersonRecord(name: ""))
        _interval = State(initialValue: String(original?.cadence ?? 14))
    }

    private var valid: Bool {
        let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 100 && value.role.count <= 120 &&
            value.context.count <= 1200 && (value.cadence == nil || (1...365).contains(Int(interval) ?? 0))
    }

    var body: some View {
        PeopleForm(title: original == nil ? "New person" : "Edit person",
                   button: original == nil ? "Add person" : "Save changes", valid: valid, save: save) {
            HStack(spacing: 12) {
                PeopleAvatar(person: value, side: 49)
                VStack(spacing: 7) {
                    TextField("Name", text: $value.name).focused($nameFocused).accessibilityLabel("Name")
                    TextField("Role or relationship", text: $value.role).accessibilityLabel("Role or relationship")
                }
            }
            HStack(spacing: 12) {
                Text("Color").font(.callout).foregroundStyle(.mutedInk)
                ForEach(PersonRecord.Tint.allCases, id: \.self) { tint in
                    Button { value.tint = tint } label: {
                        Circle().fill(tint.color).frame(width: 18, height: 18)
                            .overlay {
                                if tint == value.tint {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.paper)
                                }
                            }
                    }.buttonStyle(.plain).accessibilityLabel(tint.rawValue.capitalized)
                        .accessibilityAddTraits(value.tint == tint ? .isSelected : [])
                }
            }
            PeopleNotes(title: "Context", value: $value.context, limit: 1_200)
            HStack(spacing: 8) {
                Toggle("Check in every", isOn: Binding(get: { value.cadence != nil }, set: { enabled in
                    value.cadence = enabled ? (Int(interval) ?? 14) : nil
                }))
                TextField("14", text: $interval).frame(width: 51).multilineTextAlignment(.trailing)
                    .accessibilityLabel("Check-in interval").disabled(value.cadence == nil)
                Text(Int(interval) == 1 ? "day" : "days").foregroundStyle(.mutedInk)
                if value.cadence != nil {
                    Spacer()
                    if let days = Int(interval), (1...365).contains(days) {
                        if value.nextContact == nil {
                            let date = Planner().addingDays(days, to: value.lastContact ?? value.added)
                            InfoTag("Next " + date.formatted(.dateTime.month(.abbreviated).day()),
                                    symbol: "calendar", color: .brand, dense: true)
                        }
                    } else { Text("Use 1 to 365 days").foregroundStyle(.coral).font(.callout) }
                }
            }
            PeopleDateChoice(title: "Next check-in", base: model.now, date: $value.nextContact)
            Text(value.nextContact == nil
                 ? "The interval starts from your latest conversation or the date you added this person. Daymark never sends messages."
                 : "This date takes priority. A conversation on or after it restores the regular interval, if set.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.onAppear { nameFocused = true }
    }

    private func save() throws {
        var next = value
        next.name = next.name.trimmingCharacters(in: .whitespacesAndNewlines)
        next.role = next.role.trimmingCharacters(in: .whitespacesAndNewlines)
        next.context = next.context.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.cadence != nil { next.cadence = Int(interval) }
        if original != next {
            try model.commitPerson(next, replacing: original, message: original == nil ? "Person added" : "Person updated")
        }
        saved(next.id)
    }
}

private struct PeopleActionFields: View {
    @EnvironmentObject private var model: Workspace
    @Binding var item: PersonRecord.FollowUp
    @FocusState private var focused: Bool
    var focusOnAppear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Follow-up", selection: $item.direction) {
                ForEach(PersonRecord.Direction.allCases, id: \.self) { choice in
                    Text(choice.label).tag(choice)
                }
            }.labelsHidden().pickerStyle(.segmented)
            TextField(item.direction == .promised ? "What will you do?" : "What do you need from them?", text: $item.title)
                .focused($focused).accessibilityLabel("Follow-up title")
            if item.title.count > 240 { Text("Use up to 240 characters.").font(.caption).foregroundStyle(.coral) }
            PeopleDateChoice(title: "Due date", base: model.now, date: $item.due)
        }.onAppear { focused = focusOnAppear }
    }
}

private extension PersonRecord.FollowUp {
    var validTitle: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 240 &&
            !title.contains(where: \.isNewline)
    }
    var trimmed: Self {
        var copy = self
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }
}

struct PeopleFollowUpEditor: View {
    @EnvironmentObject private var model: Workspace
    let person: PersonRecord
    let original: PersonRecord.FollowUp?
    @State private var item: PersonRecord.FollowUp

    init(person: PersonRecord, original: PersonRecord.FollowUp?, direction: PersonRecord.Direction) {
        self.person = person
        self.original = original
        _item = State(initialValue: original ?? PersonRecord.FollowUp("", direction: direction))
    }

    var body: some View {
        PeopleForm(title: original == nil ? "New follow-up" : "Edit follow-up",
                   button: original == nil ? "Add follow-up" : "Save changes", valid: item.validTitle, save: save) {
            Label(person.name, systemImage: "person").foregroundStyle(.mutedInk).lineLimit(1).help(person.name)
            PeopleActionFields(item: $item, focusOnAppear: true)
            Text(item.taskID == nil
                 ? "The due date appears in People. You can create a separate task after saving."
                 : "Changes apply here only. The linked task keeps its own title and deadline.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save() throws {
        var next = person
        if let index = next.followUps.firstIndex(where: { $0.id == item.id }) { next.followUps[index] = item.trimmed }
        else { next.followUps.insert(item.trimmed, at: 0) }
        try model.commitPerson(next, replacing: person, message: original == nil ? "Follow-up added" : "Follow-up updated")
    }
}

struct PeopleConversationEditor: View {
    @EnvironmentObject private var model: Workspace
    let person: PersonRecord
    let original: PersonRecord.Conversation?
    @State private var entry: PersonRecord.Conversation
    @State private var include = false
    @State private var followUp = PersonRecord.FollowUp("", direction: .promised)

    init(person: PersonRecord, original: PersonRecord.Conversation?, day: Date = Date()) {
        self.person = person
        self.original = original
        _entry = State(initialValue: original ?? PersonRecord.Conversation(day: day, channel: .meeting))
    }

    var body: some View {
        PeopleForm(title: original == nil ? "Log conversation" : "Edit conversation",
                   button: original == nil ? "Log conversation" : "Save changes",
                   valid: entry.text.count <= 2_000 && (!include || followUp.validTitle), save: save) {
            HStack {
                Label(person.name, systemImage: "person").foregroundStyle(.mutedInk).lineLimit(1).help(person.name)
                Spacer()
                DatePicker("Conversation date", selection: $entry.day, in: ...model.now, displayedComponents: .date)
                    .labelsHidden().fixedSize()
            }
            Picker("Channel", selection: $entry.channel) {
                ForEach(PersonRecord.Channel.allCases, id: \.self) { item in Text(item.label).tag(item) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            PeopleNotes(title: "Notes (optional)", value: $entry.text, limit: 2_000, height: include ? 63 : 98)
            if original == nil {
                Toggle("Add a follow-up", isOn: $include)
                if include { PeopleActionFields(item: $followUp, focusOnAppear: true) }
            }
            if let date = nextDate {
                Label("Next check-in " + date.formatted(.dateTime.month(.abbreviated).day().year()), systemImage: "calendar")
                    .foregroundStyle(.mutedInk).font(.callout)
            }
        }
    }

    private var nextDate: Date? {
        var preview = person
        try? preview.log(entry, now: model.now)
        return preview.nextDate()
    }

    private func save() throws {
        var next = person
        var log = entry
        log.day = Calendar.current.startOfDay(for: log.day)
        log.text = log.text.trimmingCharacters(in: .whitespacesAndNewlines)
        try next.log(log, now: model.now)
        if include { next.followUps.insert(followUp.trimmed, at: 0) }
        try model.commitPerson(next, replacing: person, message: original == nil ? "Conversation logged" : "Conversation updated")
    }
}
