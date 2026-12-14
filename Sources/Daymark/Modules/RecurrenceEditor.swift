import SwiftUI
import DaymarkCore

/// A secondary draft. Even applying these options changes only the parent
/// editor's in-memory task. No schedule or copy exists until it is saved.
struct RecurrenceEditor: View {
    private enum Ending: String, CaseIterable { case never = "Never", date = "On date", count = "After" }
    @Environment(\.dismiss) private var dismiss
    private let item: WorkItem
    private let now: Date
    private let apply: (WorkItem) -> Void
    @State private var frequency: Repetition
    @State private var options: Recurrence
    @State private var ending: Ending
    @State private var monthlyDay: Recurrence.Weekday
    @State private var every: String
    @State private var remaining: String
    @State private var until: Date
    @State private var skipping: WorkItem?

    init(item: WorkItem, now: Date, apply: @escaping (WorkItem) -> Void) {
        self.item = item
        self.now = now
        self.apply = apply
        let rule = item.recurrence ?? Recurrence()
        _frequency = State(initialValue: item.repetition == .never ? .weekly : item.repetition)
        _options = State(initialValue: rule)
        let index = (Calendar.current.component(.weekday, from: item.day ?? now) + 5) % 7
        _monthlyDay = State(initialValue: rule.weekdays.first ?? Recurrence.Weekday.allCases[index])
        _every = State(initialValue: String(rule.every))
        _remaining = State(initialValue: String(rule.remaining ?? 5))
        _ending = State(initialValue: rule.until != nil ? .date : rule.remaining != nil ? .count : .never)
        _until = State(initialValue: rule.until ?? Planner().addingDays(90, to: item.day ?? now))
    }

    private struct Preview {
        var draft: WorkItem?
        var next = [RecurrenceForecast]()
        var issue: String?
    }
    private var customWeek: Bool { frequency == .weekly && options.basis == .planned }
    private var customMonth: Bool { frequency == .monthly && options.basis == .planned }

    private var preview: Preview {
        var draft = item
        var rule = options
        if customMonth && rule.month.needsWeekday { rule.weekdays = [monthlyDay] }
        else if !customWeek { rule.weekdays = [] }
        if !customMonth { rule.month = .sameDay }
        rule.every = Int(every) ?? 0
        rule.remaining = ending == .count ? (Int(remaining) ?? 0) : nil
        rule.until = ending == .date ? Calendar.current.startOfDay(for: until) : nil
        do {
            try draft.setRecurrence(frequency, options: rule)
            let next = try draft.upcomingRepeats(ifCompletedAt: now)
            return Preview(draft: draft, next: next)
        } catch { return Preview(issue: error.localizedDescription) }
    }

    var body: some View {
        if let skipping {
            RecurrenceAdvanceView(item: skipping, now: now, back: { self.skipping = nil }, apply: apply)
        } else { schedule }
    }

    private var schedule: some View {
        let state = preview
        return VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 9) {
                Image(systemName: "repeat").font(.system(size: 17, weight: .medium)).foregroundStyle(.iris)
                Text("Repeat task").font(.title2.bold())
                Spacer()
                if let day = item.day {
                    InfoTag(day.formatted(.dateTime.month(.abbreviated).day().year()), symbol: "calendar", color: .tide)
                        .help("Current planned day")
                }
            }
            Text(item.title.isEmpty ? "New task" : item.title)
                .font(.system(size: 14, weight: .semibold)).lineLimit(2).help(item.title)
            HStack(spacing: 7) {
                Text("Repeat")
                Spacer(minLength: 4)
                Picker("Repeat frequency", selection: $frequency) {
                    ForEach(Repetition.allCases.filter { $0 != .never }, id: \.self) {
                        Text($0.rawValue.capitalized).tag($0)
                    }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            HStack(spacing: 8) {
                Text("Every")
                numberField($every, range: Recurrence.intervalRange, name: "Repeat interval")
                Text(Int(every) == 1 ? String(frequency.units.dropLast()) : frequency.units).frame(alignment: .leading)
                Spacer(minLength: 3)
                Picker("Calculate from", selection: $options.basis) {
                    Text("Planned day").tag(Recurrence.Basis.planned)
                    Text("Completion").tag(Recurrence.Basis.completion)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            optionsRow
            Divider()
            endRow
            RecurrencePreview(dates: state.next, issue: state.issue, assumesToday: options.basis == .completion || item.day == nil)
            Divider()
            HStack {
                if item.repetition != .never {
                    Button("Stop repeating") {
                        var stopped = item
                        stopped.repetition = .never
                        apply(stopped)
                        dismiss()
                    }.help("Keep this task and its history. No further copies will be created after you save.")
                }
                if item.repetition != .never, item.day != nil, options.basis == .planned {
                    Button("Skip ahead…") { skipping = preview.draft }
                        .disabled(state.next.isEmpty)
                        .help("Move the open task to a later repeat date without marking it complete")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use schedule") {
                    // AppKit may retain a shortcut's original action even as
                    // the dates redraw. Rebuild from the live editor bindings.
                    guard let draft = preview.draft else { return }
                    apply(draft)
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(state.draft == nil)
            }
        }.padding(22).frame(width: 524)
    }

    private func numberField(_ value: Binding<String>, range: ClosedRange<Int>, name: String) -> some View {
        HStack(spacing: 4) {
            TextField(name, text: value).frame(width: 46).multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder).accessibilityLabel(name).monospacedDigit()
            Stepper(name, value: Binding(get: { Int(value.wrappedValue).flatMap { range.contains($0) ? $0 : nil } ?? range.lowerBound },
                                         set: { value.wrappedValue = String($0) }), in: range)
                .labelsHidden().fixedSize()
        }
    }

    @ViewBuilder private var optionsRow: some View {
        if customWeek {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(Recurrence.Weekday.allCases, id: \.self) { day in weekday(day) }
                }
                HStack {
                    Text(options.weekdays.isEmpty ? "Uses the weekday of the planned date." :
                            (Int(every) ?? 0) > 1 ? "Selected weeks start on Monday." : "Repeats on the selected days.")
                    Spacer()
                    if !options.weekdays.isEmpty {
                        Button("Clear days") { options.weekdays = [] }.buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }.font(.callout).foregroundStyle(.mutedInk)
            }
        } else if customMonth {
            HStack {
                Picker("On", selection: $options.month) {
                    Text("Same day number").tag(Recurrence.Month.sameDay)
                    Text("Last day").tag(Recurrence.Month.lastDay)
                    Text("First weekday").tag(Recurrence.Month.firstWeekday)
                    Text("Last weekday").tag(Recurrence.Month.lastWeekday)
                    Divider()
                    ForEach(Recurrence.Month.allCases.filter(\.needsWeekday), id: \.self) {
                        Text($0.rawValue.capitalized).tag($0)
                    }
                }.fixedSize()
                if options.month.needsWeekday {
                    Picker("Weekday", selection: $monthlyDay) {
                        ForEach(Recurrence.Weekday.allCases, id: \.self) { value in
                            Text(Calendar.current.standaloneWeekdaySymbols[(value.order + 1) % 7]).tag(value)
                        }
                    }.labelsHidden().fixedSize()
                    Text("of the month").foregroundStyle(.mutedInk)
                    Spacer()
                } else {
                    Spacer()
                    Text(options.month == .sameDay ? "Short months use their last day." :
                            options.month == .lastDay ? "Uses the last date of each month." : "Skips weekends, includes holidays.")
                        .font(.callout).foregroundStyle(.mutedInk).lineLimit(2)
                }
            }
        } else {
            let message = options.basis == .completion
                ? "An early or late finish shifts the following date."
                : item.day == nil ? "Without a planned day, the first interval starts on completion."
                : frequency == .weekdays ? "Skips weekends using your Mac’s calendar. Holidays count as weekdays."
                : "The next date follows the plan, even if you finish late."
            Text(message).font(.callout).foregroundStyle(.mutedInk).lineLimit(2)
        }
    }

    private func weekday(_ day: Recurrence.Weekday) -> some View {
        let selected = options.weekdays.contains(day)
        let index = (day.order + 1) % 7
        let calendar = Calendar.current
        let short = calendar.shortStandaloneWeekdaySymbols[index]
        let full = calendar.standaloneWeekdaySymbols[index]
        return Button {
            if options.weekdays.contains(day) { options.weekdays.removeAll { $0 == day } }
            else { options.weekdays.append(day) }
        } label: {
            HStack(spacing: 3) {
                if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                Text(short).lineLimit(1).minimumScaleFactor(0.8)
            }.font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? Color.brand : .mutedInk)
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(selected ? Color.brand.opacity(0.12) : .wash, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.brand.opacity(0.4) : .line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(full).accessibilityLabel(full)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var endRow: some View {
        HStack(spacing: 8) {
            Picker("Ends", selection: $ending) {
                ForEach(Ending.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).fixedSize()
            Spacer(minLength: 1)
            switch ending {
            case .never: EmptyView()
            case .date: DatePicker("Last allowed date", selection: $until, displayedComponents: .date).labelsHidden()
            case .count:
                numberField($remaining, range: Recurrence.countRange, name: "Remaining occurrences including this one")
                Text("including this task").font(.callout).foregroundStyle(.mutedInk)
            }
        }
    }
}
