#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor enum TableFixture {
    static func response(_ version: Int) -> Data {
        var lines = ["Code,Story,Score,Edition,Date,Reader comment"]
        let places = ["A day at the port", "The river path", "Late trains", "Island letters", "Across the bridge"]
        let scores = version == 1 ? [[9,10,9,9], [8,8,8,9], [7,7,9,7], [8,6,7,6], [5,7,5,7]]
            : [[9,10,9,10], [9,8,8,9], [6,6,9,7], [8,7,7,7], [8,7,5,7]]
        for i in 0..<4 {
            for j in 0..<5 {
                let text = ["Loved the opening", "Another chapter please", "다음 이야기도 궁금해요", "Worth rereading"][i]
                lines.append(String(format: "%04d", j + 5 * i + 1) + ",\(places[j]),\(scores[j][i]),Print,2026-11-\(10 + i),\(text)")
            }
        }
        lines.append("0021,The river path,,Print,2026-12-03,No score yet")
        lines.append("0022,Island letters,?,Print,2026-12-04,Score unclear")
        lines.append("0023,Late trains,8,Digital,2026-12-06,\"Liked the map, too\"")
        return Data(lines.joined(separator: "\r\n").utf8)
    }
    static let question = TableQuery(group: "Story", statistic: .mean, measure: "Score",
                                     filter: .init(column: "Edition", condition: .equals, value: "Print"))

    @discardableResult static func install(_ model: Workspace, long: Bool = false) throws -> TableWorkbook {
        guard model.isPreview else { throw DaymarkError("Expected a throwaway test table.") }
        let service = TableService(database: model.db)
        let first = try TableSource(data: response(1))
        let book = try service.store(first, name: long ? "서울과 부산을 오가는 여행자들의 가을 독자 설문 조사" : "Reader survey")
        let pin = try service.pin(book, name: long ? "이번 계절에 독자들이 가장 좋아한 사진 이야기" : "Reader ratings by story",
                                  version: first.id, query: question, saveNote: true)
        let next = try service.store(TableSource(data: response(2)), name: "", appendingTo: pin)
        model.reload()
        return next
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, CGSize)? {
        if name == "tableWidget" { return (AnyView(WidgetCard(module: BoardItem(.tables))), CGSize(width: 292, height: 270)) }
        if name == "tableMini" { return (AnyView(TablesWidget()), CGSize(width: 234, height: 200)) }
        if name == "tableNew" { return (AnyView(TableImport { _ in }), .zero) }
        guard let book = model.items(TableWorkbook.self).first, let item = book.findings.first,
              let source = try? TableService(database: model.db).load(book.original),
              let report = try? TableReport(source: source, query: item.query) else { return nil }
        switch name {
        case "tableImport":
            return (AnyView(TableImport(existing: book, question: item.query, sample: response(1)) { _ in }), .zero)
        case "tableRow":
            return (AnyView(TableRowDetail(source: source, record: 3)), .zero)
        case "tableShare":
            return (AnyView(TableShareSheet(book: book, finding: item)), .zero)
        case "tablePin":
            return (AnyView(TableFindingSheet(book: book, report: report, selected: "The river path") { _ in }), .zero)
        default: return nil
        }
    }
}
#endif
