import SwiftUI
import DaymarkCore

struct TableBar: View {
    let amount: Double
    let lower: Double
    let upper: Double
    var selected = false
    var body: some View {
        GeometryReader { area in
            let span = max(0, upper) - min(0, lower)
            let unit = span == 0 ? 0 : area.size.width / span
            let baseline = max(0, -lower) * unit
            let width = max(0, abs(amount) * unit)
            let fill = amount < 0 ? Color.coral : Color.tide
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(fill.opacity(0.085))
                if width > 0 {
                    RoundedRectangle(cornerRadius: min(4, width / 2))
                        .fill(selected ? Color.brand : fill.opacity(0.87))
                        .frame(width: width)
                        .offset(x: baseline + min(0, amount * unit))
                }
                if lower < 0 || span == 0 {
                    Rectangle().fill(Color.mutedInk.opacity(0.65)).frame(width: 1)
                        .offset(x: max(0, min(area.size.width - 1, baseline - 0.5)))
                }
            }
        }.accessibilityHidden(true)
    }
}

struct TablesWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var importing = false
    var body: some View {
        let books = model.items(TableWorkbook.self)
        if let book = books.first(where: { !$0.findings.isEmpty }), let result = book.findings.first {
            summary(book, result)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "tablecells").foregroundStyle(.tide).font(.title)
                Text(books.isEmpty ? "Explore a CSV" : "Pin a finding").font(.headline)
                if let book = books.first {
                    Button(book.title) { model.go(.tables, id: book.id) }.lineLimit(1)
                } else {
                    Button("Import table…") { importing = true }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .sheet(isPresented: $importing) { TableImport { id in model.go(.tables, id: id) } }
        }
    }
    private func summary(_ book: TableWorkbook, _ finding: TableFinding) -> some View {
        let values = finding.marks.map { Double($0.value) ?? 0 }
        func go(_ key: String?) {
            model.go(.tables, id: book.id, section: .tableFinding(finding.id, key))
        }
        return VStack(alignment: .leading, spacing: 6) {
            Button { go(finding.group) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(finding.title).font(.headline).lineLimit(1)
                    HStack {
                        InfoTag(finding.query.statistic.title, color: .tide, dense: true)
                        Text("\(finding.count) \(finding.count == 1 ? "row" : "rows")").font(.callout).foregroundStyle(.mutedInk)
                        Spacer(minLength: 2)
                        Text(finding.total).font(.system(size: 17, weight: .semibold)).limitTableNumber()
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(finding.query.title)
            ForEach(finding.marks) { item in
                Button { go(item.key) } label: {
                    HStack(spacing: 7) {
                        Text(item.key).font(.callout).lineLimit(1).frame(width: 93, alignment: .leading)
                        TableBar(amount: Double(item.value) ?? 0, lower: values.min() ?? 0, upper: values.max() ?? 0).frame(height: 10)
                        Text(item.value).font(.callout.weight(.medium)).limitTableNumber().frame(width: 52, alignment: .trailing)
                    }.frame(height: 20).contentShape(Rectangle())
                }.buttonStyle(.plain).help("\(item.key), \(item.value) from \(item.count) rows")
            }
            Spacer(minLength: 0)
            Button { go(finding.group) } label: {
                HStack {
                    Text(book.title).lineLimit(1)
                    Spacer(minLength: 2)
                    if book.current.id != finding.sourceID { InfoTag("New version", color: .amber, dense: true) }
                    Image(systemName: "arrow.up.right")
                }.font(.callout).foregroundStyle(.brand).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

extension View {
    func limitTableNumber() -> some View {
        self.monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
    }
}
