import SwiftUI
import DaymarkCore

struct HabitDetail: View {
    @EnvironmentObject private var model: Workspace
    let row: HabitHistory.Row
    let date: HabitHistory.Day
    let choose: (Date) -> Void
    let edit: () -> Void
    let pause: () -> Void
    let remove: () -> Void
    @State private var exact = false
    @State private var entered = ""
    @State private var showingSources = false
    private var quantity: Int? {
        guard let value = Int(entered), (0...Habit.quantityLimit).contains(value) else { return nil }
        return value
    }
    private var item: Habit { row.item }
    private var today: Bool { date.id == row.current.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .center, spacing: 15) {
                HabitRing(item: item, day: date, size: 52)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.system(size: 20, weight: .semibold))
                        .lineLimit(2).help(item.title)
                    HStack {
                        InfoTag(item.measure == .manual ? "Manual" : item.measure.title,
                                symbol: item.measure == .manual ? "hand.tap" : "arrow.triangle.2.circlepath",
                                color: item.tint.color, dense: true)
                        if let tag = item.tag {
                            InfoTag(tag, symbol: "number", color: .tide, dense: true).help(tag)
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("Edit", action: edit)
                Menu {
                    Button(row.paused ? "Resume today" : "Pause from today",
                           systemImage: row.paused ? "play" : "pause", action: pause)
                    Divider()
                    Button("Delete habit…", systemImage: "trash", role: .destructive, action: remove)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("More habit actions")
            }
            Divider()
            HStack(spacing: 9) {
                Text(today ? "Today" : date.id.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .fontWeight(.semibold)
                if !today {
                    Button("Today") { choose(row.current.id) }.buttonStyle(.plain).foregroundStyle(.brand)
                }
                Spacer()
                if date.counted {
                    InfoTag(date.description, color: date.state == .met ? .good : .mutedInk, dense: true)
                }
            }
            HStack(spacing: 10) {
                Text(date.total(item)).font(.system(size: 21, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75).help(date.total(item))
                Spacer(minLength: 0)
                controls
            }
            if date.counted {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(item.tint.color.opacity(0.12))
                        Capsule().fill(item.tint.color).frame(width: geometry.size.width * date.fraction)
                    }
                }.frame(height: 6).accessibilityHidden(true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .onChange(of: date) { exact = false; showingSources = false }
            .onChange(of: item.id) { exact = false; showingSources = false }
    }

    @ViewBuilder private var controls: some View {
        if date.state == .unavailable {
            Button("Module settings") { model.go(.settings, section: .modules) }
        } else if date.state == .skipped {
            Button("Restore day") { log(0) }
        } else if date.counted {
            if item.measure == .manual {
                if date.target == 1 {
                    Button(date.amount == 0 ? "Check in" : "Clear check-in") {
                        log(date.amount == 0 ? 1 : 0)
                    }.buttonStyle(.borderedProminent).tint(item.tint.color)
                } else {
                    IconButton("Subtract one", "minus.circle") { log(date.amount - 1) }.disabled(date.amount == 0)
                    Button("Set amount…") { entered = String(date.amount); exact = true }
                        .popover(isPresented: $exact, arrowEdge: .bottom) {
                            HStack {
                                TextField("Amount", text: $entered)
                                    .frame(width: 92).accessibilityLabel("Daily amount")
                                Button("Set") {
                                    guard let quantity else { return }
                                    exact = false
                                    log(quantity)
                                }.keyboardShortcut(.defaultAction)
                                    .disabled(quantity == nil)
                            }.padding(12)
                        }
                    IconButton("Add one", "plus.circle") { log(date.amount + 1) }
                        .disabled(date.amount >= Habit.quantityLimit)
                }
            } else {
                Button("See records") { showingSources = true }
                    .disabled(date.recordIDs.isEmpty)
                    .popover(isPresented: $showingSources) {
                        HabitRecords(item: item, date: date)
                    }
            }
            if date.amount == 0 { Button(today ? "Skip today" : "Skip day") { log(0, skip: true) } }
        } else if date.state == .paused && row.paused {
            Button("Resume", action: pause)
        }
    }

    private func log(_ value: Int, skip: Bool = false) {
        model.logHabit(item, day: date.id, amount: value, skipped: skip)
    }
}
