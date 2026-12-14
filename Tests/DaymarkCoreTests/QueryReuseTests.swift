import Foundation
import XCTest
@testable import DaymarkCore

final class QueryReuseTests: XCTestCase {
    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("reuse.sqlite"))
    }

    func testReentrantCallsDoNotDisturbTheOuterCursor() throws {
        let db = try store()
        let sql = "SELECT ? AS x UNION ALL SELECT ?"
        var rows = [String]()
        try db.memoryQuery(sql, ["a", "b"]) { parent in
            let name = memoryText(parent)
            try db.memoryQuery(sql, ["1", "2"]) { nested in
                rows.append(memoryText(parent) + memoryText(nested))
            }
            XCTAssertEqual(memoryText(parent), name)
        }
        XCTAssertEqual(rows, ["a1", "a2", "b1", "b2"])
        var values = [String]()
        try db.memoryQuery(sql, ["later"]) { values.append(memoryText($0)) }
        XCTAssertEqual(values, ["later", ""])
    }

    func testResetWhenDecodingOrBindingThrows() throws {
        let db = try store()
        let sql = "SELECT ?"
        XCTAssertThrowsError(try db.memoryQuery(sql, ["old information"]) { _ in throw DaymarkError("Stop") })
        XCTAssertThrowsError(try db.memoryQuery(sql, ["other", "excess"]))
        var value = "initial"
        try db.memoryQuery(sql) { value = memoryText($0) }
        XCTAssertEqual(value, "")
        try db.memoryQuery(sql, ["new"]) { value = memoryText($0) }
        XCTAssertEqual(value, "new")
    }

    func testFailedConstraintAndRollbackLeaveNoStaleRowsOrLocks() throws {
        let db = try store()
        let other = try Database(url: db.url)
        try db.memorySchema("CREATE TABLE example (code TEXT PRIMARY KEY)")
        let write = "INSERT INTO example(code) VALUES (?)"
        try db.memoryQuery(write, ["first"])
        XCTAssertThrowsError(try db.transaction {
            try db.memoryQuery(write, ["second"])
            try db.memoryQuery(write, ["first"])
        })
        try other.memoryQuery(write, ["second"])
        try db.memoryQuery(write, ["third"])
        var rows = [String]()
        try db.memoryQuery("SELECT code FROM example ORDER BY rowid") { rows.append(memoryText($0)) }
        XCTAssertEqual(rows, ["first", "second", "third"])
        try other.memorySchema("DROP TABLE example")
        XCTAssertThrowsError(try db.memoryQuery(write, ["old"]))
        try other.memorySchema("CREATE TABLE example (code TEXT PRIMARY KEY)")
        try db.memoryQuery(write, ["fresh"])
        try db.memoryQuery("SELECT code FROM example ORDER BY rowid") { XCTAssertEqual(memoryText($0), "fresh") }
    }
}
