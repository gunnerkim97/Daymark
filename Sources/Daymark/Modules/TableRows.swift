import SwiftUI
import DaymarkCore

struct TableRows: View {
    let source: TableSource
    let report: TableReport
    let group: String?
    @State private var selection = Section.used
    @State private var page = 0
    @State private var detail: Item?
    private let pageSize = 10

    private struct Item: Identifiable {
        let id: Int
        let problem: TableReport.Problem?
    }
    private enum Section: Hashable { case used, errors, filtered }
    private var used: [Int] {
        guard let group else { return report.included }
        return report.groups.first { $0.key == group }?.records ?? []
    }

    var body: some View {
        let all: [Int] = switch selection {
        case .used: used
        case .errors: report.excluded.map(\.id)
        case .filtered: report.filtered
        }
        let items = Array(all.dropFirst(page * pageSize).prefix(pageSize))
        let errors = Dictionary(uniqueKeysWithValues: report.excluded.map { ($0.id, $0.problem) })
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Picker("Data rows", selection: $selection) {
                    Text("Used \(used.count)").tag(Section.used)
                    Text("Excluded \(report.excluded.count)").tag(Section.errors)
                    Text("Filtered out \(report.filtered.count)").tag(Section.filtered)
                }.pickerStyle(.segmented).fixedSize().labelsHidden()
                Spacer(minLength: 0)
                if all.count > pageSize {
                    IconButton("Previous rows", "chevron.left") { page -= 1 }.disabled(page == 0)
                    Text("\(page + 1) / \((all.count + pageSize - 1) / pageSize)").monospacedDigit().font(.callout)
                    IconButton("Next rows", "chevron.right") { page += 1 }.disabled((page + 1) * pageSize >= all.count)
                }
            }
            if selection == .used, let group {
                InfoTag(group, symbol: "chart.bar", color: .brand)
            }
            if selection == .errors {
                Text("Rows with missing or invalid values across the whole question. Each row shows the first reason it was excluded.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else if selection == .filtered {
                Text("Rows outside the current filter.").font(.callout).foregroundStyle(.mutedInk)
            }
            if items.isEmpty {
                Text("No rows in this selection.").foregroundStyle(.mutedInk).padding(.vertical, 12)
            } else {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 12) {
                            Text("Record").frame(width: 64, alignment: .leading)
                            if selection == .errors { Text("Why").frame(width: 142, alignment: .leading) }
                            ForEach(source.columns, id: \.self) { label in
                                Text(label).lineLimit(1).frame(width: 127, alignment: .leading).help(label)
                            }
                        }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                            .padding(.horizontal, 8).frame(height: 26)
                        ForEach(items, id: \.self) { index in
                            Button { detail = Item(id: index, problem: errors[index]) } label: {
                                HStack(spacing: 12) {
                                    Text(verbatim: "\(index)").frame(width: 64, alignment: .leading).monospacedDigit().foregroundStyle(.brand)
                                    if selection == .errors {
                                        Text(errors[index]?.title ?? "").font(.callout).foregroundStyle(.coral)
                                            .frame(width: 142, alignment: .leading)
                                    }
                                    ForEach(source.columns.indices, id: \.self) { column in
                                        let cell = source.rows[index - 2][column]
                                        Text(verbatim: cell.isEmpty ? "—" : cell).lineLimit(1).frame(width: 127, alignment: .leading)
                                            .help(String(cell.prefix(500)))
                                    }
                                }.padding(.horizontal, 8).frame(height: 29)
                                    .background((items.firstIndex(of: index) ?? 0).isMultiple(of: 2) ? Color.wash : .clear, in: RoundedRectangle(cornerRadius: 5))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(.bottom, 6)
                }
                Text("Select a row to read every field. Record numbers include the header.").font(.callout).foregroundStyle(.mutedInk)
            }
        }.panel()
            .onChange(of: group) { page = 0; selection = .used }
            .onChange(of: selection) { page = 0 }
            .sheet(item: $detail) { item in
                TableRowDetail(source: source, record: item.id, problem: item.problem)
            }
    }
}

struct TableRowDetail: View {
    let source: TableSource
    let record: Int
    var problem: TableReport.Problem?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Record \(record)").font(.title3.weight(.semibold))
                if let problem { InfoTag(problem.title, color: .coral) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(source.columns.indices, id: \.self) { i in
                        let cell = source.rows[record - 2][i]
                        VStack(alignment: .leading, spacing: 5) {
                            Text(source.columns[i]).font(.headline).foregroundStyle(.mutedInk)
                            Text(verbatim: cell.isEmpty ? "Empty cell" : cell).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }.padding(.trailing, 7)
            }
        }.padding(20).frame(width: 485, height: 425).foregroundStyle(.ink).background(.canvas)
    }
}
