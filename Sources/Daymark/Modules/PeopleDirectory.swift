import SwiftUI
import DaymarkCore

struct PeopleDirectory: View {
    let report: PeopleReport
    let rows: [PeopleReport.Row]
    let filter: PeopleFilter
    let day: Date
    let selection: UUID?
    let searching: Bool
    let choose: (UUID) -> Void
    let open: (Date) -> Void
    let clear: () -> Void

    private var title: String {
        switch filter {
        case .all: return searching ? "Matches" : "All people"
        case .due:
            return day == report.today ? "Due by today" : day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .promised: return "I promised"
        case .waiting: return "Waiting for"
        }
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Next 7 days").font(.headline)
                        Spacer()
                        Image(systemName: "calendar").foregroundStyle(.mutedInk)
                    }
                    PeopleWeek(report: report, selected: filter == .due ? day : nil, choose: open)
                    Text("Today includes overdue items.").font(.caption).foregroundStyle(.mutedInk)
                }.panel(padding: 15)
                HStack {
                    Text(title).font(.callout.weight(.semibold))
                    Spacer()
                    Text(rows.count == 1 ? "1 person" : "\(rows.count) people")
                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }.padding(.horizontal, 3)
                if rows.isEmpty {
                    VStack(spacing: 11) {
                        Text(searching ? "No matches" : "Nobody due here").fontWeight(.medium)
                        Button("Show everyone", action: clear)
                    }.frame(maxWidth: .infinity).panel()
                } else {
                    LazyVStack(spacing: 7) {
                        ForEach(rows) { row in
                            PeopleDirectoryRow(row: row, filter: filter, day: day, today: report.today,
                                               selected: row.id == selection, choose: { choose(row.id) })
                        }
                    }
                }
            }.padding(.bottom, 14)
        }
    }
}

private struct PeopleDirectoryRow: View {
    let row: PeopleReport.Row
    let filter: PeopleFilter
    let day: Date
    let today: Date
    let selected: Bool
    let choose: () -> Void
    @State private var hover = false
    private var signal: PeopleReport.Signal? {
        row.signal(in: filter, on: day, today: today)
    }

    var body: some View {
        let person = row.person
        Button(action: choose) {
            HStack(spacing: 10) {
                PeopleAvatar(person: person)
                VStack(alignment: .leading, spacing: 6) {
                    Text(person.name).fontWeight(.semibold).lineLimit(1)
                    if let signal {
                        Label(signal.reason.label, systemImage: signal.reason.symbol)
                            .font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                    } else if !person.role.isEmpty {
                        Text(person.role).font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                    } else {
                        Text(row.open == 1 ? "1 open item" : "\(row.open) open items")
                            .font(.caption).foregroundStyle(.mutedInk)
                    }
                }
                Spacer(minLength: 0)
                if let signal {
                    PeopleDate(date: signal.day, today: today, dense: true).fixedSize()
                } else if row.open > 0 {
                    InfoTag("\(row.open)", symbol: "checklist", color: .mutedInk, dense: true)
                } else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk) }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Color.brand.opacity(0.075) : .paper, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(selected ? Color.brand.opacity(0.65) : hover ? Color.mutedInk.opacity(0.5) : .line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(person.name + (person.role.isEmpty ? "" : "\n" + person.role))
            .onHover { hover = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
