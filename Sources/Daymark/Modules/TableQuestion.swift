import SwiftUI
import DaymarkCore

struct TableQuestion: View {
    let columns: [String]
    @Binding var query: TableQuery
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            TagFlow(gap: 10) {
                Picker("Group by", selection: $query.group) {
                    ForEach(columns, id: \.self) { Text($0).tag($0) }
                }.frame(width: 215)
                Picker("Group type", selection: $query.grouping) {
                    ForEach(TableQuery.Grouping.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(width: 114)
                Picker("Statistic", selection: Binding(get: { query.statistic }, set: { choice in
                    var edited = query
                    edited.statistic = choice
                    edited.measure = choice == .count ? nil : (query.measure ?? columns.first { $0 != query.group } ?? columns.first)
                    query = edited
                })) {
                    ForEach(TableQuery.Statistic.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(width: 115)
                if query.statistic != .count {
                    Picker("Measure", selection: Binding(get: { query.measure ?? "" }, set: { query.measure = $0 })) {
                        ForEach(columns, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().frame(width: 145)
                }
                if query.statistic != .count || query.filter?.condition.numeric == true {
                    Picker("Decimals", selection: $query.mark) {
                        ForEach(TableQuery.DecimalMark.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    }.pickerStyle(.segmented).fixedSize()
                }
                if query.filter == nil {
                    Button("Filter", systemImage: "line.3.horizontal.decrease.circle") {
                        query.filter = .init(column: query.group, condition: .contains)
                    }
                }
            }
            if query.grouping != .value {
                Text("Dates must use YYYY-MM-DD. Other values appear in Excluded.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            if let filter = query.filter {
                HStack(spacing: 9) {
                    Picker("Filter column", selection: Binding(get: { filter.column }, set: { query.filter?.column = $0 })) {
                        ForEach(columns, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().frame(maxWidth: 156, alignment: .leading)
                    Picker("Match", selection: Binding(get: { filter.condition }, set: { next in
                        query.filter = .init(column: filter.column, condition: next, value: next == .blank ? "" : filter.value)
                    })) {
                        ForEach(TableQuery.Condition.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().fixedSize()
                    if filter.condition != .blank {
                        TextField("Filter value", text: Binding(get: { filter.value }, set: { query.filter?.value = $0 }))
                            .frame(maxWidth: 210, alignment: .leading)
                    }
                    IconButton("Remove filter", "xmark.circle") { query.filter = nil }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }
}

struct TablePlot: View {
    let report: TableReport
    @Binding var selected: String?
    @State private var visibleCount = 8
    var body: some View {
        let lower = report.negativeBound, upper = report.positiveBound
        let chosen = report.groups.first { $0.key == selected }
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.query.title).font(.headline).lineLimit(2)
                    if let filter = report.query.details { Text(filter).foregroundStyle(.mutedInk).font(.callout).lineLimit(1) }
                }
                Spacer(minLength: 3)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(chosen?.text ?? report.total.map(TableReport.string) ?? "—").font(.system(size: 22, weight: .semibold)).limitTableNumber().foregroundStyle(chosen == nil ? Color.ink : Color.brand)
                    Text(chosen.map { "\($0.records.count) of \(report.included.count) rows" } ?? "\(report.included.count) contributing").font(.callout).foregroundStyle(.mutedInk)
                }.layoutPriority(1)
            }
            if report.groups.isEmpty {
                Text("No contributing rows. Check the filters and excluded values.").foregroundStyle(.mutedInk).padding(.vertical, 20)
            } else {
                let limit = min(visibleCount, report.groups.count)
                ForEach(report.groups.prefix(limit)) { group in
                    mark(group, lower: lower, upper: upper)
                }
                if let selected, !report.groups.prefix(limit).contains(where: { $0.key == selected }),
                   let group = report.groups.first(where: { $0.key == selected }) {
                    Divider()
                    mark(group, lower: lower, upper: upper)
                }
                HStack(spacing: 9) {
                    if report.groups.count > limit {
                        Button("Show more") { visibleCount += 20 }.controlSize(.small)
                    }
                    Text("\(limit) of \(report.groups.count) groups").font(.callout).foregroundStyle(.mutedInk)
                    Spacer()
                    if selected != nil { Button("Clear selection") { selected = nil }.controlSize(.small) }
                }
            }
        }.panel()
    }
    private func mark(_ group: TableReport.Group, lower: Double, upper: Double) -> some View {
        let active = selected == group.key
        return Button { selected = selected == group.key ? nil : group.key } label: {
            HStack(spacing: 11) {
                Text(verbatim: group.key).lineLimit(1).font(.system(size: 13, weight: active ? .semibold : .medium))
                    .frame(width: 117, alignment: .leading)
                TableBar(amount: group.amount, lower: lower, upper: upper, selected: active).frame(height: 18)
                Text(group.text).limitTableNumber().frame(width: 82, alignment: .trailing)
                Image(systemName: active ? "checkmark.circle.fill" : "chevron.right")
                    .font(.callout).foregroundStyle(active ? Color.brand : Color.mutedInk).frame(width: 14)
            }.frame(height: 23).foregroundStyle(active ? Color.brand : Color.ink)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(group.key), \(group.text), \(group.records.count) contributing rows")
            .accessibilityAddTraits(active ? .isSelected : [])
            .help("\(group.key)  \(group.text)\n\(group.records.count) rows")
    }
}
