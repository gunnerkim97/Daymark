import SwiftUI
import DaymarkCore

struct HabitsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var selected: UUID?
    @State private var day: Date?
    @State private var paused = false
    @State private var new = false
    @State private var edit: Habit?
    @State private var deletion: Habit?
    @State private var filter = ""

    var body: some View {
        HabitData(days: 91) { report in
            GeometryReader { proxy in
                let width = proxy.size.width
                VStack(alignment: .leading, spacing: 14) {
                    if report.rows.isEmpty {
                        welcome
                    } else {
                        toolbar(report)
                        page(report, width: width)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .onChange(of: model.location, initial: true) { _, location in
                selected = location.id
                day = location.date
                filter = ""
                paused = report.rows.first { $0.id == selected }?.paused ?? false
            }
            .onChange(of: report.rows.map(\.id)) {
                if !report.rows.contains(where: { $0.paused == paused }) { paused.toggle() }
            }
        }
        .sheet(isPresented: $new) { HabitEditor { id in select(id, paused: false) } }
        .sheet(item: $edit) { value in HabitEditor(original: value) { id in select(id, paused: self.paused) } }
        .confirmationDialog("Delete this habit?", isPresented: Binding(get: { deletion != nil },
            set: { if !$0 { deletion = nil } }), presenting: deletion) { item in
                Button("Delete habit", role: .destructive) {
                    if model.changeHabit(item, nil, notice: "Habit deleted") { selected = nil; day = nil }
                }
                Button("Cancel", role: .cancel) { deletion = nil }
            } message: { item in
                Text("This removes “\(item.title)” and its check-ins. Tasks and Focus sessions stay in their own modules.")
            }
    }

    private func select(_ id: UUID, paused value: Bool) {
        filter = ""
        selected = id
        day = nil
        paused = value
    }

    private func toolbar(_ report: HabitHistory) -> some View {
        ModuleToolbar {
            if report.rows.contains(where: \.paused) {
                Picker("Habits", selection: $paused) {
                    Text("Active").tag(false)
                    Text("Paused").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 154)
                    .onChange(of: paused) { filter = ""; day = nil }
            } else if !report.due.isEmpty {
                InfoTag("\(report.completed) of \(report.due.count) today", symbol: "checkmark.circle", color: .good)
            }
            Spacer()
            if report.rows.count >= 5 {
                TextField("Find a habit", text: $filter).frame(maxWidth: 173)
            }
            Button("New habit", systemImage: "plus") { new = true }.buttonStyle(.borderedProminent)
        }
    }

    private var welcome: some View {
        VStack(spacing: 15) {
            Image(systemName: "leaf").font(.system(size: 31)).foregroundStyle(.good)
            Text("What would you like to repeat?").font(.title3.weight(.semibold))
            Text("Check in by hand, or set a daily goal for completed tasks or minutes of Focus.")
                .frame(maxWidth: 355).multilineTextAlignment(.center).foregroundStyle(.mutedInk)
            Button("New habit", systemImage: "plus") { new = true }.buttonStyle(.borderedProminent)
        }.frame(maxWidth: .infinity).padding(.vertical, 45).panel()
    }

    @ViewBuilder private func page(_ report: HabitHistory, width: CGFloat) -> some View {
        let matching = report.rows.filter { row in
            row.paused == paused && (filter.isEmpty || row.item.title.localizedStandardContains(filter))
        }
        if let row = matching.first(where: { $0.id == selected }) ?? matching.first {
            if width >= 820 {
                let columns = HabitColumns(matching)
                HStack(alignment: .top, spacing: 18) {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(matching) { value in
                                listRow(value, active: row.id == value.id, columns: columns)
                            }
                        }.padding(2)
                    }.frame(width: min(317, max(260, width * 0.30)))
                    PageScroll { detail(row) }
                }
            } else {
                HStack {
                    Menu {
                        ForEach(matching) { value in
                            Button(value.item.title, systemImage: value.item.symbol.image) {
                                selected = value.id; day = nil
                            }
                        }
                    } label: { Text(row.item.title).lineLimit(1) }.frame(maxWidth: 310, alignment: .leading)
                    Spacer()
                    let index = matching.firstIndex(where: { $0.id == row.id }) ?? 0
                    Text("\(index + 1) / \(matching.count)").font(.callout).foregroundStyle(.mutedInk)
                    Button { selected = matching[max(0,index - 1)].id; day = nil } label: { Image(systemName: "chevron.left") }
                        .disabled(index == 0).accessibilityLabel("Previous habit")
                    Button { selected = matching[min(matching.count - 1,index + 1)].id; day = nil } label: {
                        Image(systemName: "chevron.right")
                    }.disabled(index == matching.count - 1).accessibilityLabel("Next habit")
                }
                PageScroll { detail(row) }
            }
        } else {
            EmptyPanel("No habits here", symbol: "leaf", message: filter.isEmpty ? "Add a habit or change the filter." : "Try a shorter name.")
                .frame(maxWidth: .infinity).panel()
        }
    }

    private func listRow(_ row: HabitHistory.Row, active: Bool, columns: HabitColumns) -> some View {
        let item = row.item
        return Button { selected = row.id; day = nil } label: {
            HStack(spacing: 12) {
                HabitRing(item: item, day: row.current)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).fontWeight(.semibold).lineLimit(2)
                    columns.value(row)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(active ? item.tint.color.opacity(0.085) : .paper, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(active ? item.tint.color.opacity(0.7) : .mutedInk.opacity(0.07)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).multilineTextAlignment(.leading).help(item.title)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func detail(_ row: HabitHistory.Row) -> some View {
        let item = row.item
        let date = row.days.first(where: { $0.id == day }) ?? row.current
        return VStack(alignment: .leading, spacing: 14) {
            HabitDetail(row: row, date: date, choose: { day = $0 }, edit: { edit = item }, pause: {
                do {
                    let goal = Habit.Goal(from: model.now, target: item.goal.target, days: item.goal.days, paused: !row.paused)
                    let next = try item.editing(title: item.title, symbol: item.symbol, tint: item.tint, goal: goal)
                    if model.changeHabit(item, next, notice: row.paused ? "Habit resumed" : "Habit paused") {
                        select(row.id, paused: !row.paused)
                    }
                } catch { model.report(error) }
            }, remove: { deletion = item })
            HabitCalendar(row: row, selected: date.id, choose: { day = $0 })
        }.padding(.bottom, 18)
    }
}
