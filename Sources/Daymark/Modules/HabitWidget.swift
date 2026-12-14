import SwiftUI
import DaymarkCore

struct HabitWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var creating = false

    var body: some View {
        HabitData(days: 7) { report in
            if report.rows.isEmpty {
                VStack(spacing: 13) {
                    Image(systemName: "leaf").font(.system(size: 24)).foregroundStyle(.good)
                    Text("Start a small habit").font(.headline)
                    Button("New habit", systemImage: "plus") { creating = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if report.due.isEmpty {
                Button { model.go(.habits) } label: {
                    VStack(spacing: 13) {
                        Image(systemName: "sun.max").font(.title2).foregroundStyle(.amber)
                        Text("Nothing due today").font(.headline)
                        Text("See all habits").foregroundStyle(.brand)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                detail(report)
            }
        }.sheet(isPresented: $creating) { HabitEditor() }
    }

    private func detail(_ report: HabitHistory) -> some View {
        let ordered = report.due.filter { $0.current.state != .met } + report.due.filter { $0.current.state == .met }
        return VStack(alignment: .leading, spacing: 9) {
            Button { model.go(.habits, date: report.today) } label: {
                HStack {
                    Text("\(report.completed) of \(report.due.count) today").fontWeight(.semibold)
                    Spacer()
                    Text("View all").font(.callout).foregroundStyle(.brand)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            ForEach(ordered.prefix(3)) { row in
                HStack(spacing: 7) {
                    Button { model.go(.habits, id: row.id, date: report.today) } label: {
                        HStack(spacing: 9) {
                            HabitRing(item: row.item, day: row.current, size: 31)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.item.title).fontWeight(.medium).lineLimit(1).help(row.item.title)
                                Text(row.current.total(row.item)).font(.caption).foregroundStyle(.mutedInk)
                                    .lineLimit(1).monospacedDigit()
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if row.item.measure == .manual && row.current.state != .met {
                        let value = row.current.amount + 1
                        IconButton("Add one to " + row.item.title, row.current.target == 1 ? "checkmark.circle" : "plus.circle") {
                            model.logHabit(row.item, day: report.today, amount: value)
                        }
                    } else {
                        IconButton("View " + row.item.title, "chevron.right") { model.go(.habits, id: row.id, date: report.today) }
                    }
                }.frame(height: 44)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
