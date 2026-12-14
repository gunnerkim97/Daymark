import XCTest
@testable import DaymarkCore

final class TableTests: XCTestCase {
    private func table(_ body: String, _ separator: TableSource.Separator = .comma) throws -> TableSource {
        try TableSource(data: Data(body.utf8), separator: separator)
    }
    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("test.sqlite"))
    }

    func testQuotesNewlinesBOMAndIdentifiersAreLossless() throws {
        let source = try table("\u{feff}Code,Venue,Text\r\n0012,\"서울, 강릉\",\"A \"\"quote\"\"\r\nwith a newline\"\r\n\r\n0013,Busan,=SUM(A1:A3)\r\n")
        XCTAssertEqual(source.columns, ["Code","Venue","Text"])
        XCTAssertEqual(source.rows[0], ["0012","서울, 강릉","A \"quote\"\r\nwith a newline"])
        XCTAssertEqual(source.rows[1], ["0013","Busan","=SUM(A1:A3)"])
        let tab = try table("A\tB\tC\r\n\"one\ttwo\"\t\t", .tab)
        XCTAssertEqual(tab.rows, [["one\ttwo","",""]])
        let empty = try table("A\n\"\"\n")
        XCTAssertEqual(empty.rows, [[""]])
        let parsed = try TableReport(source: source, query: .init(group: "Code"))
        XCTAssertEqual(parsed.groups.first?.key, "0012")
        XCTAssertEqual(parsed.groups.last?.records, [3])
    }

    func testRejectInvalidUTF8BrokenQuotesHeadingsAndRowWidths() throws {
        for input in ["A,B", "A\n", " ,x\n1,2", "A,a\n1,2", "A\n\"unfinished", "A\nab\"cd", "A\n\"x\"y", "A,B\n1", "A\n1,2",
                      "A\n" + String(repeating: "a", count: 32_769)] {
            XCTAssertThrowsError(try table(input))
        }
        XCTAssertThrowsError(try TableSource(data: Data([0xff,0xfe])))
        XCTAssertThrowsError(try TableSource(data: Data([65,10,0,41])))
        XCTAssertThrowsError(try table("A\n" + String(repeating: "1\n", count: TableSource.rowLimit + 1)))
    }

    func testExactDecimalsNegativeBucketsAndExcludedCells() throws {
        let source = try table("Station;Fare\nA;0,1\nA;0,2\nA;bad\nB;-1,5\nC;\n;10\nB;2.1", .semicolon)
        var question = TableQuery(group: "Station", statistic: .sum, measure: "Fare", mark: .comma)
        let report = try TableReport(source: source, query: question)
        XCTAssertEqual(report.total, Decimal(string: "-1.2"))
        XCTAssertEqual(report.groups.map(\.text), ["0.3","-1.5"])
        XCTAssertEqual(report.negativeBound, -1.5)
        XCTAssertEqual(report.positiveBound, 0.3)
        XCTAssertEqual(report.included, [2,3,5])
        XCTAssertEqual(report.excluded.map(\.problem), [.invalidNumber, .blankNumber, .blankGroup, .invalidNumber])
        XCTAssertEqual(report.rowCount, 7)
        question.statistic = .mean
        XCTAssertEqual(try TableReport(source: source, query: question).total, Decimal(string: "-0.4"))
        question.statistic = .maximum
        XCTAssertEqual(try TableReport(source: source, query: question).total, Decimal(string: "0.2"))
        question.statistic = .minimum
        XCTAssertEqual(try TableReport(source: source, query: question).total, Decimal(string: "-1.5"))
        for bad in ["1,000","1.12 USD", ".","1.","1e12","--1","1.2.3","NaN","1/3","-","1.000000001"] {
            XCTAssertNil(TableQuery.DecimalMark.point.number(bad))
        }
    }

    func testGroupingRequiresUnambiguousValidDates() throws {
        let source = try table("Date,Count\n2024-02-29,1\n2024-02-28,3\n2023-02-29,0\n3/4/25,1\n2023-12-31,4\n2024-12-01,5\n2024-04-31,3")
        var query = TableQuery(group: "Date", grouping: .month)
        let report = try TableReport(source: source, query: query)
        XCTAssertEqual(report.groups.map(\.key), ["2023-12","2024-02","2024-12"])
        XCTAssertEqual(report.groups[1].records, [2,3])
        XCTAssertEqual(report.excluded.map(\.id), [4,5,8])
        query.grouping = .year
        XCTAssertEqual(try TableReport(source: source, query: query).groups.last?.text, "3")
        query.grouping = .day
        XCTAssertEqual(try TableReport(source: source, query: query).groups.count, 4)
        query.grouping = .value
        XCTAssertEqual(try TableReport(source: source, query: query).excluded.count, 0)
    }

    func testFilterAndExclusionAccountingDoesNotTurnMissingValuesIntoZeros() throws {
        let source = try table("Group,Price\nopen,1\nOpen,-2\nClosed,0\nOpen,\nMissing,unknown")
        var question = TableQuery(group: "Group", filter: .init(column: "Price", condition: .greater, value: "0"))
        let report = try TableReport(source: source, query: question)
        XCTAssertEqual(report.included, [2])
        XCTAssertEqual(report.filtered, [3,4])
        XCTAssertEqual(report.excluded.map(\.id), [5,6])
        XCTAssertEqual(report.rowCount, source.rows.count)
        question.filter = .init(column: "Group", condition: .contains, value: "open")
        XCTAssertEqual(try TableReport(source: source, query: question).included, [2,3,5])
        question.filter = .init(column: "Price", condition: .blank)
        XCTAssertEqual(try TableReport(source: source, query: question).included, [5])
        question.filter = .init(column: "Group", condition: .equals, value: "Absent")
        XCTAssertNil(try TableReport(source: source, query: question).total)
        question.filter = .init(column: "Price", condition: .less, value: "5%")
        XCTAssertThrowsError(try TableReport(source: source, query: question))
    }

    func testFindingKeepsOriginalSourceAfterColumnReorderAndLaterRevision() throws {
        let db = try database()
        let service = TableService(database: db)
        let a = try table("Group,Price,Person\nA,1,Secret\nA,2,Secret\nB,5,Secret\nA,4,Secret")
        let b = try table("Price,Person,Group\n8,Secret,A\n5,Secret,C")
        let book = try service.store(a, name: "Orders")
        let query = TableQuery(group: "Group", statistic: .sum, measure: "Price")
        let pinned = try service.pin(book, name: "Total for A", version: a.id, query: query, group: "A", saveNote: true)
        let item = try XCTUnwrap(pinned.findings.first)
        XCTAssertEqual(item.total, "7")
        XCTAssertFalse(item.shared)
        let note = try XCTUnwrap(db.all(Note.self).first)
        XCTAssertTrue(note.body.contains("2–3, 5"))
        XCTAssertFalse(note.body.contains("Secret"))
        XCTAssertEqual(item.noteID, note.id)
        XCTAssertThrowsError(try service.store(b, name: "", appendingTo: book))
        XCTAssertNil(try db.get(TableSource.self, id: b.id))
        let revised = try service.store(b, name: "", appendingTo: pinned)
        XCTAssertEqual(revised.findings.first, item)
        XCTAssertEqual(try service.load(revised.original), a)
        XCTAssertEqual(try service.load(revised.current), b)
        let report = try TableReport(source: b, query: query)
        let changes = try report.changes(from: TableReport(source: a, query: query))
        XCTAssertEqual(changes.map(\.key), ["A","B","C"])
        XCTAssertEqual(changes.first?.difference, 1)
        XCTAssertNil(changes.last?.before)
        XCTAssertNil(changes[1].after)
        XCTAssertThrowsError(try service.update(pinned, to: pinned.sharing(item.id, allowed: true)))
        let permitted = try revised.sharing(item.id, allowed: true)
        try service.update(revised, to: permitted)
        XCTAssertThrowsError(try service.delete(revised))
        try service.delete(permitted)
        XCTAssertEqual(try db.all(TableSource.self).count, 0)
        XCTAssertEqual(try db.all(Note.self), [note])
    }

    func testOriginalRevisionRejectsDifferentColumnsDuplicateSourceAndUnknownGroup() throws {
        let source = try table("Name,Cost\nA,1")
        let book = try TableWorkbook(title: "Inventory", source: source)
        XCTAssertThrowsError(try book.appending(source))
        XCTAssertThrowsError(try book.appending(table("Name,Cost\nA,1")))
        XCTAssertThrowsError(try book.appending(table("Name,Price\nB,1")))
        let report = try TableReport(source: source, query: .init(group: "Name"))
        XCTAssertThrowsError(try TableFinding(title: "Missing", report: report, group: "C"))
        XCTAssertThrowsError(try TableReport(source: source, query: .init(group: "Price")))
    }
}
