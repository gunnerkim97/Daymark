import SwiftUI
import DaymarkCore

struct PeopleWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var creating = false

    var body: some View {
        PeopleData { report in
            if report.rows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "person.2").font(.system(size: 23)).foregroundStyle(.coral)
                    Text("Keep in touch").font(.headline)
                    Button("New person", systemImage: "plus") { creating = true }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    if proxy.size.width >= 470 {
                        HStack(spacing: 19) {
                            VStack(alignment: .leading, spacing: 16) {
                                heading(report)
                                PeopleWeek(report: report) { day in
                                    model.go(.people, date: day, section: .peopleDue)
                                }
                                Text("Today includes overdue items.").font(.caption).foregroundStyle(.mutedInk)
                            }.frame(width: proxy.size.width * 0.42)
                            Divider().frame(height: 155)
                            VStack(spacing: 12) { names(report, limit: 3) }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            heading(report)
                            PeopleWeek(report: report, small: true) { day in
                                model.go(.people, date: day, section: .peopleDue)
                            }
                            names(report, limit: 2)
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
        .sheet(isPresented: $creating) {
            PersonEditor(original: nil) { id in model.go(.people, id: id) }
        }
    }

    private func heading(_ report: PeopleReport) -> some View {
        HStack(spacing: 6) {
            let count = report.days.first?.count ?? 0
            Button { model.go(.people, section: .peopleDue) } label: {
                InfoTag(count == 0 ? "None due" : "\(count) due", symbol: "calendar",
                        color: count == 0 ? .good : .coral)
            }.buttonStyle(.plain).help("People due today or earlier")
            Spacer(minLength: 0)
            Button("All people") { model.go(.people) }
                .buttonStyle(.plain).font(.callout).foregroundStyle(.brand)
        }
    }

    @ViewBuilder private func names(_ report: PeopleReport, limit: Int) -> some View {
        let upcoming = report.rows.filter { $0.first != nil }
        if upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("No follow-ups scheduled").fontWeight(.medium)
                Button("Choose a person") { model.go(.people) }.buttonStyle(.plain).foregroundStyle(.brand)
            }.frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        } else {
            ForEach(upcoming.prefix(limit)) { row in
                if let first = row.first {
                    Button { model.go(.people, id: row.id) } label: {
                        HStack(spacing: 8) {
                            PeopleAvatar(person: row.person, side: 31)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.person.name).fontWeight(.medium).lineLimit(1).help(row.person.name)
                                Label(first.reason.label, systemImage: first.reason.symbol)
                                    .font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            PeopleDate(date: first.day, today: report.today, dense: true).fixedSize()
                        }.frame(height: 41).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
