import DaymarkCore
import SwiftUI

struct DaysTogetherEditor: View {
    enum Tab: String, CaseIterable { case dates = "Dates", people = "People", marks = "Calendar" }
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: TogetherPlan?
    @State private var plan: TogetherPlan
    @State private var selection: Date
    @State private var tab: Tab
    @State private var person = 0
    @State private var problem: String?
    @State private var removePerson = false

    init(_ draft: TogetherPlan, replacing original: TogetherPlan? = nil, tab: Tab = .dates) {
        self.original = original
        _plan = State(initialValue: draft)
        _selection = State(initialValue: draft.first)
        _tab = State(initialValue: tab)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(original == nil ? "New break" : "Edit break").font(.title2.weight(.semibold))
                Spacer()
                Picker("Section", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case .dates: dates
                    case .people: people
                    case .marks: marks
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
            }
            if let issue = plan.issue() ?? problem {
                Text(issue).foregroundStyle(.coral).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Label("No bookings", systemImage: "lock").font(.caption).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Save plan" : "Save changes") { save() }
                    .disabled(plan.issue() != nil).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 536, height: 448)
        .onChange(of: plan) { problem = nil }
        .confirmationDialog("Remove this person and their dated exceptions?", isPresented: $removePerson) {
            Button("Remove person", role: .destructive) {
                guard person > 0, plan.people.count > 2, plan.people.indices.contains(person) else { return }
                let index = person
                person = 0
                plan.people.remove(at: index)
            }
        }
    }

    private func save() {
        do {
            let saved = try TogetherService(model.db).save(plan, replacing: original)
            model.reload()
            dismiss()
            let date = original == nil ? selection : model.location.date
            model.go(.days, id: saved.id, date: date)
        } catch { problem = error.localizedDescription }
    }

    private var dates: some View {
        Group {
            TextField("Plan name", text: $plan.title).textFieldStyle(.roundedBorder)
            Grid(alignment: .leading, horizontalSpacing: 13, verticalSpacing: 12) {
                GridRow {
                    Text("First date")
                    DatePicker("First date", selection: Binding(get: { plan.first }, set: {
                        plan.first = Calendar.current.startOfDay(for: $0)
                        selection = plan.first
                    }), displayedComponents: .date).labelsHidden().datePickerStyle(.field)
                    Text(plan.first, format: .dateTime.weekday(.wide)).foregroundStyle(.mutedInk)
                }
                GridRow {
                    Text("Search window")
                    Stepper(plan.count == 1 ? "1 day" : "\(plan.count) days", value: $plan.count, in: plan.length...31)
                        .frame(width: 124).monospacedDigit()
                    Text(DaysText.dates(plan.first, Planner().addingDays(plan.count - 1, to: plan.first)))
                        .foregroundStyle(.mutedInk)
                }
                GridRow {
                    Text("Time together")
                    Stepper(plan.length == 1 ? "1 day" : "\(plan.length) days", value: $plan.length, in: 1...min(14, plan.count))
                        .frame(width: 124).monospacedDigit().disabled(!plan.pins.isEmpty)
                    let starts = plan.count - plan.length + 1
                    Text(plan.pins.isEmpty ? (starts == 1 ? "1 possible start" : "\(starts) possible starts") : "Unpin to change length")
                        .foregroundStyle(.mutedInk)
                }
            }
            Divider()
            HStack {
                Text("\(plan.people.count) people").fontWeight(.medium)
                Spacer()
                Button("Set weekly patterns") { tab = .people }
                Button("Mark specific days") { tab = .marks }
            }
            Toggle("Include this plan in CLI and MCP totals", isOn: $plan.shareCounts)
            Text("Connected tools can read counts of shared plans, pins and first choices. Names, dates and markings stay private.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var people: some View {
        if plan.people.indices.contains(person) {
            HStack {
                Picker("Person", selection: $person) {
                    ForEach(plan.people.indices, id: \.self) { index in
                        Text(verbatim: plan.people[index].name).lineLimit(1).tag(index)
                    }
                }.labelsHidden().frame(maxWidth: 254, alignment: .leading)
                Spacer(minLength: 2)
                Button("Add", systemImage: "plus") {
                    let existing = Set(plan.people.map(\.name))
                    var index = 2
                    while existing.contains("Person \(index)") { index += 1 }
                    plan.people.append(.init("Person \(index)", week: Array(repeating: .unknown, count: 7)))
                    person = plan.people.count - 1
                }.disabled(plan.people.count == 6)
                Button("Remove") { removePerson = true }.disabled(person == 0 || plan.people.count <= 2)
            }
            HStack {
                TextField("Name", text: $plan.people[person].name).textFieldStyle(.roundedBorder)
                Stepper("Leave days    \(plan.people[person].allowance)", value: $plan.people[person].allowance, in: 0...31)
                    .monospacedDigit().fixedSize()
            }
            HStack {
                Text("Usual week").font(.headline)
                Spacer()
                if person == 0 {
                    Toggle("Follow my Planner hours", isOn: $plan.followsHours)
                        .disabled(!plan.followsHours && (!model.daysAvailable || model.weeklyHours == nil))
                }
                Menu("Set week") {
                    Button("Work Monday to Friday") { setWeek(TogetherPerson.weekdays) }
                    Button("All free") { setWeek(Array(repeating: .free, count: 7)) }
                    Button("All unknown") { setWeek(Array(repeating: .unknown, count: 7)) }
                }.fixedSize()
            }
            if person == 0 && plan.followsHours {
                Text(model.daysAvailable && model.weeklyHours != nil ?
                     "The weekly schedule and dated exceptions in Planner supply your working days." :
                     "Without active Planner hours, your days remain unknown unless you mark dates by hand.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                week
            }
            HStack {
                let count = plan.people[person].exceptions.count
                Text(count == 1 ? "1 dated override" : "\(count) dated overrides").foregroundStyle(.mutedInk).monospacedDigit()
                Spacer()
                if count > 0 { Button("Clear overrides") { plan.people[person].exceptions.removeAll() } }
            }
            Text("Click a weekday to change its pattern. Overrides stay on their original dates. Work costs one day of leave. Busy days stay protected.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func setWeek(_ week: [TogetherMark]) {
        if person == 0 { plan.followsHours = false }
        plan.people[person].week = week
    }

    private var week: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                let index = (Calendar.current.firstWeekday - 1 + offset) % 7
                let mark = plan.people[person].week[index]
                VStack(spacing: 5) {
                    Text(Calendar.current.shortWeekdaySymbols[index]).font(.caption).foregroundStyle(.mutedInk)
                    Button { plan.people[person].week[index] = mark.next } label: {
                        Text(mark.label).font(.system(size: 12, weight: .medium)).foregroundStyle(mark.color)
                            .lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, minHeight: 31)
                            .background(mark.color.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(Calendar.current.weekdaySymbols[index]).accessibilityValue(mark.label)
                        .help("Click to cycle. Control-click to choose a mark.")
                        .contextMenu {
                            ForEach(TogetherMark.allCases, id: \.self) { value in
                                Button(value.label, systemImage: value.symbol) { plan.people[person].week[index] = value }
                            }
                        }
                }
            }
        }
    }

    @ViewBuilder private var marks: some View {
        if let board = TogetherBoard(plan: plan, schedule: .init(now: model.now, hours: model.daysAvailable ? model.weeklyHours : nil)),
           let span = board.option(selection) ?? board.options.first {
            DaysGrid(board: board, span: span, showWork: false, select: { selection = $0 }, edit: { plan = $0 })
            HStack {
                Text(span.dates).fontWeight(.semibold)
                InfoTag(span.state == .clear ? "Fits leave" : span.state.rawValue, color: span.color)
                Spacer()
                Text("Leave only").foregroundStyle(.mutedInk)
            }
            Text("Click a date to set the start. Mark each day with F, W, B or U. Press R to restore the weekly pattern. Save to check Planner.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Review the dates and names before marking the calendar.").foregroundStyle(.mutedInk)
        }
    }
}
