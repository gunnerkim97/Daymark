import SwiftUI

extension Habit.Tint {
    var pocketColor: Color {
        switch self {
        case .teal: .teal
        case .blue: .blue
        case .violet: .purple
        case .orange: .orange
        case .rose: .pink
        case .green: .green
        }
    }
}

extension Habit.Symbol {
    var pocketIcon: String {
        switch self {
        case .leaf: "leaf"
        case .book: "book"
        case .music: "music.note"
        case .water: "drop"
        case .walk: "figure.walk"
        case .pencil: "pencil"
        case .sun: "sun.max"
        case .heart: "heart"
        case .focus: "timer"
        case .tasks: "checklist"
        }
    }
}

private extension HabitHistory.Day {
    var label: String {
        switch state {
        case .met: "Goal met"
        case .partial: "In progress"
        case .open: "Open"
        case .missed: "No entry"
        case .skipped: "Skipped"
        case .rest: "Rest day"
        case .paused: "Paused"
        case .future: "Coming up"
        case .earlier: "Before start"
        case .unavailable: "Unavailable"
        }
    }

    func detail(_ item: Habit) -> String {
        guard counted else { return label }
        let unit = item.measure == .tasks && target == 1 ? "task" : item.unit
        return "\(amount) of \(target)" + (unit.isEmpty ? "" : " \(unit)")
    }

    var symbol: String {
        switch state {
        case .met: "checkmark.circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .open, .missed: "circle"
        case .skipped: "minus.circle"
        default: "minus"
        }
    }
}

struct PocketHabits: View {
    @EnvironmentObject private var store: PocketStore
    @State private var editor: Editor?
    private enum Editor: Identifiable {
        case goal(Habit?)
        case day(Habit, HabitHistory.Day)
        var id: String {
            switch self {
            case .goal(let habit): "goal-\(habit?.id.uuidString ?? "new")"
            case .day(let habit, let day): "\(habit.id)-\(day.id)"
            }
        }
    }

    var body: some View {
        let history = HabitHistory(habits: store.habits, now: store.now, days: 7, tasks: store.tasks, sessions: store.sessions)
        List {
            if history.rows.isEmpty {
                ContentUnavailableView {
                    Label("Start a habit", systemImage: "leaf")
                } description: {
                    Text("Set a daily target or count completed tasks automatically.")
                } actions: {
                    Button("New habit") { editor = .goal(nil) }.buttonStyle(.bordered)
                }
            } else {
                summary(history)
                ForEach(history.rows) { row in
                    Section {
                        PocketHabitRow(row: row) { editor = .goal(row.item) } inspect: { day in
                            editor = .day(row.item, day)
                        }
                        .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                    }
                }
            }
        }
        .listSectionSpacing(12)
        .navigationTitle("Habits")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("New habit", systemImage: "plus") { editor = .goal(nil) }
            }
        }
        .sheet(item: $editor) { selection in
            switch selection {
            case .goal(let item): PocketHabitEditor(habit: item)
            case .day(let item, let day): PocketHabitDayEditor(habit: item, day: day)
            }
        }
    }

    private func summary(_ history: HabitHistory) -> some View {
        let opportunities = history.rows.reduce(0) { $0 + $1.opportunities }
        let met = history.rows.reduce(0) { $0 + $1.met }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Today", systemImage: "checkmark.seal.fill").foregroundStyle(.teal)
                Spacer()
                Text(history.due.isEmpty ? "None due" : "\(history.completed) of \(history.due.count) met")
                    .monospacedDigit()
            }.font(.headline)
            if opportunities > 0 {
                ProgressView(value: Double(met), total: Double(opportunities)) {
                    Text("Last 7 days")
                } currentValueLabel: {
                    Text("\(met) of \(opportunities) goals met").monospacedDigit()
                }.font(.subheadline).tint(.teal)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct PocketHabitRow: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let row: HabitHistory.Row
    let edit: () -> Void
    let inspect: (HabitHistory.Day) -> Void
    private var item: Habit { row.item }
    private var today: HabitHistory.Day { row.current }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: edit) {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol.pocketIcon)
                            .font(.title3).foregroundStyle(item.tint.pocketColor)
                            .frame(width: 38, height: 38)
                            .background(item.tint.pocketColor.opacity(0.12), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.headline).lineLimit(3)
                            if let tag = item.tag {
                                Label(tag, systemImage: "number").font(.caption).foregroundStyle(.secondary)
                            }
                            if item.measure == .focus {
                                Label("On this device", systemImage: "timer").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(today.detail(item)).monospacedDigit().font(.subheadline)
                                .foregroundStyle(today.state == .met ? Color.teal : Color.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "pencil").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Edit \(item.title)")
                .accessibilityValue(today.detail(item))
                quickAction
            }
            if typeSize.isAccessibilitySize {
                ScrollView(.horizontal) { week }.defaultScrollAnchor(.trailing)
            } else { week }
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var quickAction: some View {
        if item.measure == .manual && today.counted {
            let undo = today.target == 1 && today.amount == 1
            let increase = today.amount < today.target
            Button {
                if undo { store.record(item, count: 0) }
                else if increase { store.record(item, count: today.amount + 1) }
                else { inspect(today) }
            } label: {
                Image(systemName: increase ? "plus.circle.fill" : "checkmark.circle.fill")
                    .font(.title).foregroundStyle(.teal)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel((undo ? "Undo check-in for " : increase ? "Add one to " : "Set amount for ") + item.title)
            .accessibilityValue(today.detail(item))
        } else if today.editable {
            Button { inspect(today) } label: {
                Image(systemName: today.state == .skipped ? "arrow.uturn.backward.circle" : "checklist")
                    .font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Details for \(item.title)")
        }
    }

    private var week: some View {
        HStack(spacing: 0) {
            ForEach(row.days) { day in
                let current = day.id == today.id
                Button { inspect(day) } label: {
                    VStack(spacing: 5) {
                        Text(day.id.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption.weight(current ? .bold : .regular))
                            .foregroundStyle(current ? Color.primary : Color.secondary)
                        Image(systemName: day.symbol).font(.body)
                            .foregroundStyle(day.amount > 0 ? Color.teal : Color.secondary)
                    }
                    .padding(.vertical, 5)
                    .frame(minWidth: typeSize.isAccessibilitySize ? 56 : 0, maxWidth: .infinity, minHeight: 44)
                    .background(current ? Color.teal.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("\(item.title), \(day.id.formatted(date: .complete, time: .omitted))")
                .accessibilityValue(day.counted ? "\(day.label), \(day.detail(item))" : day.label)
            }
        }
    }
}

private struct PocketHabitDayEditor: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    let habit: Habit
    let day: HabitHistory.Day
    @State private var amount: String
    @State private var problem: String?

    init(habit: Habit, day: HabitHistory.Day) {
        self.habit = habit
        self.day = day
        _amount = State(initialValue: String(day.amount))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(habit.title).font(.headline)
                    LabeledContent(day.counted ? day.label : "Schedule", value: day.detail(habit)).monospacedDigit()
                }
                if day.counted && habit.measure == .manual {
                    Section {
                        HStack {
                            TextField("Amount", text: $amount).keyboardType(.numberPad).monospacedDigit()
                                .accessibilityLabel("Daily amount")
                            if !habit.unit.isEmpty { Text(habit.unit).foregroundStyle(.secondary) }
                        }
                    } footer: { Text("Enter the total for this day. Zero clears the check-in.") }
                } else if day.counted && habit.measure == .tasks {
                    let ids = Set(day.recordIDs)
                    Section("Completed tasks") {
                        if ids.isEmpty { Text("None recorded").foregroundStyle(.secondary) }
                        ForEach(store.tasks.filter { ids.contains($0.id) }) { item in
                            Label(item.title, systemImage: "checkmark.circle.fill")
                        }
                    }
                } else if day.counted && habit.measure == .focus {
                    let ids = Set(day.recordIDs)
                    Section("Focus on this device") {
                        if ids.isEmpty { Text("None recorded").foregroundStyle(.secondary) }
                        ForEach(store.sessions.filter { ids.contains($0.id) }) { session in
                            LabeledContent(session.title, value: Duration.seconds(session.accumulated).formatted(.time(pattern: .minuteSecond)))
                                .monospacedDigit()
                        }
                    }
                }
                if day.editable && day.amount == 0 && amount == "0" {
                    Button(day.state == .skipped ? "Restore day" : "Skip day") {
                        set(0, skipped: day.state != .skipped)
                    }
                }
            }
            .navigationTitle(day.id.formatted(date: .abbreviated, time: .omitted))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if day.counted && habit.measure == .manual {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { if let value = Int(amount) { set(value) } }
                            .disabled(!(0...Habit.quantityLimit).contains(Int(amount) ?? -1))
                    }
                }
            }
            .alert("Couldn’t update check-in", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
    }

    private func set(_ value: Int, skipped: Bool = false) {
        do {
            let next = try habit.recording(day: day.id, amount: value, skipped: skipped)
            try HabitService(database: store.database).replace(habit, with: next)
            store.attempt { try store.refresh() }
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
