import DaymarkCore
import SwiftUI

/// Reuse the same column definitions in Import and in the records below a
/// chart. Sampling always starts at the first source row, so changing pages,
/// a selection or the Used / Excluded tab keeps its numeric alignment.
struct TableColumnLayout {
    let numeric: Set<Int>
    private let wide: Set<Int>

    init(_ source: TableSource, query: TableQuery?) {
        let numbers = Set(source.columns.indices.filter { index in
            let name = source.columns[index]
            if let query {
                if query.statistic != .count, query.measure == name { return true }
                if let filter = query.filter, filter.condition.numeric, filter.column == name { return true }
                if query.group == name { return false }
            }
            // A short, conservative sample is enough for presentation. Keep
            // textual codes such as 0012 distinct from decimal quantities.
            var found = false
            for row in source.rows.prefix(24) {
                let value = row[index]
                guard value.utf8.count <= 64 else { return false }
                let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                if text.first == "0", text.dropFirst().first?.isNumber == true { return false }
                let number = query.map { $0.mark.number(text) != nil } ??
                    (TableQuery.DecimalMark.point.number(text) != nil || TableQuery.DecimalMark.comma.number(text) != nil)
                guard number else { return false }
                found = true
            }
            return found
        })
        numeric = numbers
        // Let unusually precise values use the horizontal scroll area before
        // scaling the text. Headers and values share this same decision.
        wide = Set(numbers.filter { column in
            source.rows.prefix(24).contains { (16...22).contains($0[column].utf8.count) }
        })
    }

    private func width(_ index: Int) -> CGFloat { wide.contains(index) ? 178 : 127 }

    func header(_ title: String, at index: Int) -> some View {
        Text(verbatim: title).lineLimit(1).frame(width: width(index), alignment: numeric.contains(index) ? .trailing : .leading)
            .help(title)
    }

    func cell(_ value: String, at index: Int) -> some View {
        let number = numeric.contains(index)
        return Text(verbatim: value.isEmpty ? "—" : value)
            .lineLimit(1).monospacedDigit().minimumScaleFactor(number ? 0.68 : 1)
            .frame(width: width(index), alignment: number ? .trailing : .leading)
            .help(String(value.prefix(500)))
    }
}
