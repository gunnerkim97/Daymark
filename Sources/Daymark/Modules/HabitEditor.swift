import SwiftUI
import DaymarkCore

struct HabitEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: Habit?
    let saved: (UUID) -> Void
    @State private var title: String
    @State private var measure: Habit.Measure
    @State private var amount: String
    @State private var unit: String
    @State private var tag: String
    @State private var symbol: Habit.Symbol
    @State private var tint: Habit.Tint
    @State private var days: Set<Recurrence.Weekday>
    @State private var problem: String?
    @FocusState private var focus: Bool

    init(original: Habit? = nil, saved: @escaping (UUID) -> Void = { _ in }) {
        self.original = original
        self.saved = saved
        _title = State(initialValue: original?.title ?? "")
        _measure = State(initialValue: original?.measure ?? .manual)
        _amount = State(initialValue: String(original?.goal.target ?? 1))
        _unit = State(initialValue: original?.unit ?? "")
        _tag = State(initialValue: original?.tag ?? "")
        _symbol = State(initialValue: original?.symbol ?? .leaf)
        _tint = State(initialValue: original?.tint ?? .teal)
        _days = State(initialValue: Set(original?.goal.days ?? Recurrence.Weekday.allCases))
    }

    private var available: Bool {
        if original != nil { return true }
        return model.enabled(.habits) && (measure != .tasks || model.enabled(.tasks))
            && (measure != .focus || model.enabled(.focus))
    }
    private var valid: Bool {
        available && !days.isEmpty && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (1...(measure == .focus ? 1440 : Habit.quantityLimit)).contains(Int(amount) ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "New habit" : "Edit habit").font(.title3.weight(.semibold))
            HStack(spacing: 12) {
                Image(systemName: symbol.image).font(.system(size: 19, weight: .medium))
                    .foregroundStyle(tint.color).frame(width: 42, height: 42)
                    .background(tint.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                TextField("Read before bed", text: $title).textFieldStyle(.plain)
                    .font(.system(size: 19, weight: .semibold)).focused($focus).accessibilityLabel("Habit name")
            }
            if original == nil {
                HStack {
                    Text("Try").foregroundStyle(.mutedInk)
                    Button("Read 10 pages") { preset("Read", 10, "pages", .book, .violet) }
                    Button("Go for a walk") { preset("Go for a walk", 1, "", .walk, .green) }
                    Button("Practice piano") { preset("Practice piano", 15, "min", .music, .teal) }
                }.controlSize(.small)
            }
            Divider()
            HStack {
                Text("Measure").fontWeight(.medium)
                Spacer()
                if original == nil {
                    Picker("Measure", selection: $measure) {
                        Text("Check in").tag(Habit.Measure.manual)
                        if model.enabled(.focus) { Text("Focus minutes").tag(Habit.Measure.focus) }
                        if model.enabled(.tasks) { Text("Tasks completed").tag(Habit.Measure.tasks) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        .onChange(of: measure) {
                            if measure == .focus { symbol = .focus; amount = "25" }
                            else if measure == .tasks { symbol = .tasks; amount = "3" }
                        }
                } else { InfoTag(measure.title, color: tint.color) }
            }
            HStack(spacing: 10) {
                Text("Daily goal")
                TextField("1", text: $amount).frame(width: 68).multilineTextAlignment(.trailing)
                    .accessibilityLabel("Daily goal")
                if measure == .manual {
                    TextField("Unit (optional)", text: $unit).frame(width: 142).disabled(original != nil)
                } else if measure == .tasks {
                    Text("tasks")
                    Image(systemName: "number").foregroundStyle(.mutedInk)
                    TextField("Any tag", text: $tag).frame(width: 142).disabled(original != nil)
                } else { Text("minutes") }
            }
            if measure != .manual {
                Text(measure == .tasks ? "Uses completed tasks. Reopening a task updates that day." :
                    "Counts finished work sessions and time logs on the day they ended.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            HStack(spacing: 8) {
                ForEach(Recurrence.Weekday.allCases, id: \.self) { weekday in
                    let selected = days.contains(weekday)
                    Button {
                        if selected { days.remove(weekday) } else { days.insert(weekday) }
                    } label: {
                        Text(weekday.rawValue.capitalized)
                            .font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 29)
                            .foregroundStyle(selected ? tint.color : .mutedInk)
                            .background(selected ? tint.color.opacity(0.12) : Color.mutedInk.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack {
                Button("Every day") { days = Set(Recurrence.Weekday.allCases) }
                Button("Weekdays") { days = Set(Recurrence.Weekday.allCases.prefix(5)) }
                Spacer()
                Text(days.isEmpty ? "Select a day" : "\(days.count) of 7 days").foregroundStyle(days.isEmpty ? Color.amber : .mutedInk)
            }.controlSize(.small)
            Divider()
            HStack(spacing: 6) {
                Menu {
                    ForEach(Habit.Symbol.allCases, id: \.self) { choice in
                        Button(choice.rawValue.capitalized, systemImage: choice.image) { symbol = choice }
                    }
                } label: { Label("Icon", systemImage: symbol.image) }.fixedSize()
                Spacer()
                ForEach(Habit.Tint.allCases, id: \.self) { choice in
                    Button { tint = choice } label: {
                        Circle().fill(choice.color).frame(width: 23, height: 23)
                            .overlay { if tint == choice { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.paper) } }
                    }.buttonStyle(.plain).accessibilityLabel(choice.rawValue.capitalized)
                        .accessibilityAddTraits(choice == tint ? .isSelected : [])
                }
            }
            if let problem { Text(problem).foregroundStyle(.coral).lineLimit(3) }
            HStack {
                Text(original == nil ? "Starts today" : "Changes apply from today").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Create habit" : "Save") { save() }.keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(22).frame(width: 506).foregroundStyle(.ink).tint(.brand)
            .onAppear { focus = original == nil }
    }

    private func preset(_ title: String, _ target: Int, _ unit: String, _ symbol: Habit.Symbol, _ tint: Habit.Tint) {
        measure = .manual
        self.title = title
        self.amount = String(target)
        self.unit = unit
        self.symbol = symbol
        self.tint = tint
    }

    private func save() {
        guard valid, let target = Int(amount) else { return }
        let goal = Habit.Goal(from: model.now, target: target, days: Array(days), paused: original?.goal.paused ?? false)
        do {
            let item = try original?.editing(title: title, symbol: symbol, tint: tint, goal: goal)
                ?? Habit(title: title, measure: measure, unit: unit, tag: measure == .tasks ? tag : nil,
                         symbol: symbol, tint: tint, goal: goal)
            try item.validate()
            if model.changeHabit(original, item, notice: original == nil ? "Habit created" : "Habit updated") {
                saved(item.id)
                dismiss()
            } else { problem = "Couldn’t save. Review the current habit." }
        } catch { problem = error.localizedDescription }
    }
}
