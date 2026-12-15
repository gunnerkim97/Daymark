import SwiftUI

struct PocketHabitEditor: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    private let original: Habit?
    private let initial: Fields
    @State private var fields: Fields
    @State private var problem: String?
    @State private var discard = false

    private struct Fields: Equatable {
        var title: String
        var measure: Habit.Measure
        var unit: String
        var tag: String
        var target: String
        var paused: Bool
        var days: Set<Recurrence.Weekday>
        var symbol: Habit.Symbol
        var tint: Habit.Tint

        init(_ habit: Habit?) {
            title = habit?.title ?? ""
            measure = habit?.measure ?? .manual
            unit = habit?.unit ?? ""
            tag = habit?.tag ?? ""
            target = String(habit?.goal.target ?? 1)
            paused = habit?.goal.paused ?? false
            days = Set(habit?.goal.days ?? Recurrence.Weekday.allCases)
            symbol = habit?.symbol ?? .leaf
            tint = habit?.tint ?? .teal
        }
    }

    init(habit: Habit?) {
        original = habit
        initial = Fields(habit)
        _fields = State(initialValue: initial)
    }

    private var limit: Int { fields.measure == .focus ? 1440 : Habit.quantityLimit }
    private var validTarget: Bool { (1...limit).contains(Int(fields.target) ?? 0) }
    private var changed: Bool { fields != initial }
    private var valid: Bool {
        validTarget && !fields.days.isEmpty && !fields.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: fields.symbol.pocketIcon).font(.title3)
                            .foregroundStyle(fields.tint.pocketColor)
                            .frame(width: 38, height: 38)
                            .background(fields.tint.pocketColor.opacity(0.12), in: Circle())
                        TextField("Habit name", text: $fields.title)
                            .font(.title3.weight(.medium)).focused($titleFocused)
                    }
                    Picker("Symbol", selection: $fields.symbol) {
                        ForEach(Habit.Symbol.allCases, id: \.self) { icon in
                            Label(icon.rawValue.capitalized, systemImage: icon.pocketIcon).tag(icon)
                        }
                    }
                    Picker("Color", selection: $fields.tint) {
                        ForEach(Habit.Tint.allCases, id: \.self) { tint in
                            Label(tint.rawValue.capitalized, systemImage: "circle.fill")
                                .foregroundStyle(tint.pocketColor).tag(tint)
                        }
                    }
                }
                measurement
                schedule
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(original == nil ? "New habit" : "Edit habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { discard = true } else { dismiss() } }
                        .confirmationDialog("Discard changes?", isPresented: $discard, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!valid || !changed)
                }
            }
            .onAppear { titleFocused = original == nil }
            .alert("Couldn’t save habit", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
        .interactiveDismissDisabled(changed)
    }

    private var measurement: some View {
        Section {
            if let original {
                LabeledContent("Measure", value: original.measure.title)
                if let tag = original.tag { LabeledContent("Task tag", value: tag) }
                if original.measure == .manual && !original.unit.isEmpty {
                    LabeledContent("Unit", value: original.unit)
                }
            } else {
                Picker("Measure", selection: $fields.measure) {
                    Text(Habit.Measure.manual.title).tag(Habit.Measure.manual)
                    Text(Habit.Measure.tasks.title).tag(Habit.Measure.tasks)
                    Text(Habit.Measure.focus.title).tag(Habit.Measure.focus)
                }
                if fields.measure == .tasks {
                    TextField("Task tag, optional", text: $fields.tag)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } else if fields.measure == .manual {
                    TextField("Unit, like pages or glasses", text: $fields.unit)
                }
            }
            LabeledContent("Daily target") {
                TextField("Target", text: $fields.target).keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing).monospacedDigit()
                    .accessibilityLabel("Daily target")
            }
            if !validTarget {
                Text("Enter a target from 1 to \(limit).").foregroundStyle(.red).font(.footnote)
            }
        } header: {
            Text("Goal")
        } footer: {
            switch fields.measure {
            case .manual: Text("Use the plus button for one check-in. Tap a weekday to set its total.")
            case .tasks: Text("Count tasks completed on each scheduled day. An empty tag counts all tasks.")
            case .focus: Text("Only sessions finished on this device count toward this goal.")
            }
        }
    }

    private var schedule: some View {
        Section {
            if original != nil { Toggle("Paused", isOn: $fields.paused).tint(.teal) }
            ForEach(Recurrence.Weekday.allCases, id: \.self) { day in
                let label = Calendar.current.standaloneWeekdaySymbols[(day.order + 1) % 7]
                let selected = fields.days.contains(day)
                Button {
                    if selected { fields.days.remove(day) } else { fields.days.insert(day) }
                } label: {
                    HStack {
                        Text(label)
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color.teal : Color.secondary)
                    }.frame(minHeight: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        } header: {
            Text("Repeat")
        } footer: {
            if fields.days.isEmpty { Text("Select at least one weekday.").foregroundStyle(.red) }
            else if original != nil { Text("Goal and schedule changes take effect today. Earlier targets stay intact.") }
        }
    }

    private func save() {
        guard valid, let target = Int(fields.target) else { return }
        do {
            let goal = Habit.Goal(from: Date(), target: target, days: Array(fields.days), paused: fields.paused)
            let updated: Habit
            if let original {
                updated = try original.editing(title: fields.title, symbol: fields.symbol, tint: fields.tint, goal: goal)
            } else {
                let tag = fields.tag.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "#" })
                updated = Habit(title: fields.title, measure: fields.measure, unit: fields.unit,
                                tag: fields.measure == .tasks ? String(tag) : nil,
                                symbol: fields.symbol, tint: fields.tint, goal: goal)
            }
            try HabitService(database: store.database).replace(original, with: updated)
            store.attempt { try store.refresh() }
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
