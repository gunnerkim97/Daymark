import SwiftUI
import DaymarkCore

extension Workspace {
    func openTime(starting date: Date, days: Int, fallback: Range<Int>, gap: Int) -> [WorkHoursCapacity] {
        let request = PlannerRequest(day: date, days: days, start: fallback.lowerBound, end: fallback.upperBound,
                                     gap: gap, workHours: weeklyHours)
        return Planner().capacities(tasks: planningTasks, request: request)
    }
    var workHours: WorkHours? { item(WorkHours.self, id: WorkHours.recordID) }
    var weeklyHours: WorkHours? { workHours?.enabled == true ? workHours : nil }
}

struct WorkHoursSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selectedDay: Int
    @State private var exceptionDate: Date
    @State private var profile: WorkHours
    @State private var showExceptions: Bool
    @State private var issue: String?
    @State private var undo: WorkHours?
    @State private var copied: String?
    @State private var original: WorkHours?
    private let calendar = Calendar.current

    init(original: WorkHours?, date: Date, fallback: Range<Int>, exceptions: Bool = false) {
        _original = State(initialValue: original)
        _profile = State(initialValue: original ?? WorkHours(start: fallback.lowerBound, end: fallback.upperBound))
        _exceptionDate = State(initialValue: Calendar.current.startOfDay(for: date))
        _selectedDay = State(initialValue: Calendar.current.component(.weekday, from: date) - 1)
        _showExceptions = State(initialValue: exceptions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Working hours").font(.system(size: 20, weight: .semibold))
                Spacer()
                Toggle("Use weekly hours", isOn: $profile.enabled).toggleStyle(.switch).controlSize(.small)
            }
            HStack {
                Picker("Working hours", selection: $showExceptions) {
                    Text("Week").tag(false)
                    Text("Exceptions").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if !profile.enabled {
                    InfoTag("Paused", symbol: "pause", color: .mutedInk)
                } else if showExceptions {
                    let count = profile.exceptions.count
                    InfoTag(count == 1 ? "1 date" : "\(count) dates", symbol: "calendar", color: .iris)
                } else {
                    let total = profile.week.reduce(0) { $0 + $1.minutes }
                    InfoTag(Display.minutes(total) + " per week", symbol: "clock", color: .tide)
                }
            }
            if profile.week.count == 7 {
                if showExceptions { exceptions } else { week }
            } else {
                Button("Reset week") { profile = WorkHours() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !profile.enabled {
                        Label("The planner will use simple hours. These weekly rules will stay saved.",
                              systemImage: "pause.circle").foregroundStyle(.mutedInk)
                    }
                    editor
                }.padding(.horizontal, 1).padding(.bottom, 4)
            }
            if let problem = issue ?? profile.issue {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
                    .lineLimit(2).font(.system(size: 12, weight: .medium))
            }
            HStack {
                if let copied, let undo {
                    Text(copied).font(.system(size: 12)).foregroundStyle(.good).lineLimit(1)
                    Button("Undo") { profile = undo; clearUndo() }.buttonStyle(.link)
                } else {
                    Text("Existing tasks keep their times.").font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save hours", action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(profile.issue != nil)
            }
        }.padding(21).frame(width: 556, height: 490).background(.canvas)
            .onChange(of: profile) { issue = nil }
    }

    private var week: some View {
        HStack(spacing: 6) {
            let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 }
            ForEach(order, id: \.self) { index in
                let day = profile.week[index]
                let chosen = index == selectedDay
                Button { selectedDay = index } label: {
                    VStack(spacing: 5) {
                        Text(calendar.shortWeekdaySymbols[index]).font(.system(size: 13, weight: .semibold))
                        Text(day.issue != nil ? "Check" : (day.working ? Display.minutes(day.minutes) : "Off"))
                            .font(.system(size: 11.5, weight: .medium)).monospacedDigit().lineLimit(1)
                            .foregroundStyle(day.issue != nil ? .coral : (chosen ? .brand : .mutedInk))
                        WorkHoursBar(day: day).frame(height: 5)
                    }.frame(maxWidth: .infinity)
                        .padding(.horizontal, 6).padding(.vertical, 9)
                        .foregroundStyle(chosen ? .brand : (day.working ? .ink : .mutedInk))
                        .background(chosen ? Color.brand.opacity(0.1) : Color.paper, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? .brand : .line, lineWidth: 1))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(calendar.weekdaySymbols[index])
                    .accessibilityValue(day.working ? "\(day.minutes) work minutes" : "Day off")
                    .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    private var exceptions: some View {
        HStack {
            DatePicker("Date", selection: Binding(get: { exceptionDate }, set: {
                exceptionDate = calendar.startOfDay(for: $0)
            }), displayedComponents: .date)
            Spacer()
            if !profile.exceptions.isEmpty {
                Menu("Saved dates") {
                    ForEach(profile.exceptions.sorted { $0.date < $1.date }) { item in
                        Button(item.date.formatted(date: .abbreviated, time: .omitted)) { exceptionDate = item.date }
                    }
                }.fixedSize()
            }
            if profile.exceptions.contains(where: { $0.date == exceptionDate }) {
                Button("Use regular hours") {
                    undo = profile
                    copied = "Exception removed"
                    profile.exceptions.removeAll { $0.date == exceptionDate }
                }
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private var editor: some View {
        if showExceptions {
            if let item = profile.exceptions.first(where: { $0.date == exceptionDate }) {
                let binding = Binding<WorkHoursDay>(get: {
                    profile.exceptions.first(where: { $0.date == item.date })?.hours ?? item.hours
                }, set: { value in
                    guard let index = profile.exceptions.firstIndex(where: { $0.date == item.date }) else { return }
                    clearUndo()
                    profile.exceptions[index].hours = value
                })
                WorkHoursDayEditor(title: exceptionDate.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
                                   day: binding, copy: nil).id(item.date)
            } else {
                let usual = profile.hours(on: exceptionDate)
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Text(exceptionDate, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                            .font(.system(size: 16, weight: .semibold))
                        Spacer()
                        InfoTag("Regular hours", symbol: "calendar", color: .tide)
                    }
                    if usual.working {
                        Text("\(Display.time(usual.start))–\(Display.time(usual.end))")
                            .font(.system(size: 19, weight: .medium)).monospacedDigit()
                    } else {
                        Text("Usually a day off").foregroundStyle(.mutedInk)
                    }
                    WorkHoursBar(day: usual).frame(height: 9)
                    HStack {
                        Button("Set different hours", systemImage: "clock") { setException(usual, working: true) }
                        if usual.working {
                            Button("Take day off", systemImage: "sun.max") { setException(usual, working: false) }
                        }
                    }
                }.panel(padding: 16)
                Text("Exceptions replace the weekly schedule on one date only.")
                    .foregroundStyle(.mutedInk).font(.system(size: 12))
            }
        } else if profile.week.indices.contains(selectedDay) {
            let index = selectedDay
            let rule = Binding<WorkHoursDay>(get: { profile.week[index] }, set: { value in
                clearUndo()
                profile.week[index] = value
            })
            WorkHoursDayEditor(title: calendar.weekdaySymbols[selectedDay], day: rule, copy: copyDay)
                .id(index)
        }
    }

    private func clearUndo() { undo = nil; copied = nil }

    private func setException(_ rule: WorkHoursDay, working: Bool) {
        var custom = rule
        custom.working = working
        clearUndo()
        profile.exceptions.append(.init(date: exceptionDate, hours: custom))
    }

    private func copyDay(everyDay: Bool) {
        undo = profile
        let chosen = profile.week[selectedDay]
        for index in profile.week.indices where everyDay || (1...5).contains(index) {
            profile.week[index] = chosen
        }
        copied = everyDay ? "Copied to all days" : "Copied to Monday–Friday"
    }

    private func save() {
        do {
            try profile.save(replacing: original, in: model.db)
            model.reload()
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
