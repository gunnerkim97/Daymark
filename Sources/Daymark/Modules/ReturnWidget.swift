import DaymarkCore
import SwiftUI

struct ReturnWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var queue = false

    private struct Key: Equatable {
        let windows: UUID?
        let tasks: UUID?
        let minute: Int
        let calendar: Calendar
        let lastRead: Date?
        let busy: Int
    }

    private struct Snapshot: Sendable {
        let rows: [ReturnRow]
        let conflict: Bool
    }

    var body: some View {
        if !model.returnAvailable {
            Button { model.go(.settings) } label: {
                Label("Enable Tasks and Planner", systemImage: "gearshape")
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.buttonStyle(.plain).foregroundStyle(.mutedInk)
        } else { content }
    }

    private var content: some View {
        let now = model.now
        let windows = model.items(ReturnWindow.self)
        let items = model.dependencies.items
        let check = !queue
        let tasks = check ? model.planningTasks : []
        let key = Key(windows: model.stamp(ReturnWindow.self), tasks: model.stamp(WorkItem.self),
                      minute: Int(now.timeIntervalSince1970 / 60), calendar: .current,
                      lastRead: model.calendarConnection.lastRead, busy: model.calendarConnection.blocks.count)
        return WidgetProjection(key: key, compute: {
            let rows = ReturnRow.sorted(windows, tasks: items, now: now, calendar: key.calendar)
            let conflict = check && rows.first?.conflict(in: tasks, planner: Planner(calendar: key.calendar)) == true
            return Snapshot(rows: rows, conflict: conflict)
        }) { snapshot in
            if let first = snapshot.rows.first {
                let window = first.window
                let calendar = model.calendarConnection
                let stable = first.current && !snapshot.conflict &&
                    calendar.ready(for: window.launch.start, days: window.nextDay ? 2 : 1)
                if queue { list(snapshot.rows) }
                else if glance { compact(first, stable: stable) }
                else { next(first, stable: stable) }
            } else { empty }
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            if !glance {
                EmptyPanel(queue ? "No pairs yet" : "When should you return?", symbol: ModuleID.returnWindows.symbol,
                           message: queue ? "See the next visits and the date of each return." :
                               "Block two visits and leave the wait available for other work.")
            }
            Button(queue ? "Try an example" : "New pair", systemImage: queue ? "arrow.right" : "plus") {
                model.go(.returnWindows, section: queue ? .returnExample : .returnNew)
            }.buttonStyle(.bordered).frame(maxWidth: .infinity)
        }
    }

    private func compact(_ row: ReturnRow, stable: Bool) -> some View {
        let same = Calendar.current.isDate(row.window.latest, inSameDayAs: model.now)
        let latest = ReturnText.time(row.window.latest, seconds: true)
        let deadline = same ? "Latest start \(latest)" : "By \(ReturnText.day(row.window.latest))  \(latest)"
        let caption = row.complete ? row.label : (stable ? deadline : "Check visits in Planner")
        return GlanceRecord(row.title, detail: caption, symbol: ModuleID.returnWindows.symbol,
                            color: stable ? row.phase.color : .amber) { open(row) }
    }

    private func next(_ row: ReturnRow, stable: Bool) -> some View {
        let window = row.window
        return VStack(alignment: .leading, spacing: 9) {
            Button { open(row) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        InfoTag(stable ? row.label : "Check visits", color: stable ? row.phase.color : .amber, dense: true)
                        Spacer(minLength: 4)
                        Text(ReturnText.day(window.check.start)).font(.callout).foregroundStyle(.mutedInk)
                    }
                    Text(verbatim: row.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ReturnDiagram(window, compact: true)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open the return window for " + row.title)
            HStack(alignment: .top, spacing: 12) {
                metric("Booked", value: window.check.start, row: row)
                Divider().frame(height: 34)
                metric("Latest start", value: window.latest, row: row)
            }
            Divider()
            if let item = row.check {
                Button {
                    if let task = model.dependencies.items[item.id] { model.editTask(task) }
                } label: {
                    HStack {
                        Label("Return task", systemImage: "arrow.up.right.square").foregroundStyle(.returnInk)
                        Spacer()
                        Text(Display.minutes(item.duration)).monospacedDigit().foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open " + row.title)
            } else { Button("Check missing task") { open(row) } }
        }
    }

    private func metric(_ title: String, value: Date, row: ReturnRow) -> some View {
        Button { open(row) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.mutedInk)
                let same = Calendar.current.isDate(value, inSameDayAs: row.window.check.start)
                let text = same ? ReturnText.time(value, seconds: true) :
                    ReturnText.day(value) + " " + ReturnText.time(value, seconds: true)
                Text(text).font(.system(size: same ? 17 : 13, weight: .semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func list(_ rows: [ReturnRow]) -> some View {
        if glance {
            GlanceRecord(rows.count == 1 ? "1 saved pair" : "\(rows.count) saved pairs", detail: "See all visits",
                         symbol: "calendar", color: .returnInk) { model.go(.returnWindows) }
        } else {
            VStack(alignment: .leading, spacing: 9) {
                Button { model.go(.returnWindows) } label: {
                    HStack {
                        Text("All windows").font(.callout.weight(.medium)).foregroundStyle(.returnInk)
                        Spacer()
                        Text("\(rows.count)").monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                ForEach(rows.prefix(3)) { row in
                    Divider()
                    Button { open(row) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: row.title).fontWeight(.medium).lineLimit(1)
                                Text(row.label).font(.callout).foregroundStyle(row.phase.color).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(ReturnText.time(row.window.check.start)).fontWeight(.medium)
                                Text(ReturnText.day(row.window.check.start)).font(.callout).foregroundStyle(.mutedInk)
                            }.frame(width: 62, alignment: .trailing).monospacedDigit()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(row.title)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func open(_ row: ReturnRow) { model.go(.returnWindows, id: row.id) }
}
