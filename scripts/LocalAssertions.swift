// Lightweight assertions for Macs with Command Line Tools only. The canonical
// CI suite uses XCTest. Fail fast, including the call site of a failing check.
@_exported import Foundation

class XCTestCase {
    var cleanups: [() throws -> Void] = []
    func addTeardownBlock(_ action: @escaping () throws -> Void) { cleanups.append(action) }
    func cleanUp() throws { for action in cleanups.reversed() { try action() } }
}
func XCTFail(_ detail: String = "", file: StaticString = #fileID, line: UInt = #line) -> Never {
    fatalError("Assertion failed. " + detail, file: file, line: line)
}
func XCTAssertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if lhs != rhs { XCTFail("\(lhs) != \(rhs). " + msg, file: file, line: line) }
}
func XCTAssertEqual(_ lhs: Double, _ rhs: Double, accuracy: Double, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if !(abs(lhs - rhs) <= accuracy) { XCTFail("\(lhs) != \(rhs). " + msg, file: file, line: line) }
}
func XCTAssertNotEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if lhs == rhs { XCTFail(msg, file: file, line: line) }
}
func XCTAssertLessThanOrEqual<T: Comparable>(_ lhs: T, _ rhs: T, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if lhs > rhs { XCTFail(msg, file: file, line: line) }
}
func XCTAssertGreaterThan<T: Comparable>(_ lhs: T, _ rhs: T, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if lhs <= rhs { XCTFail(msg, file: file, line: line) }
}
func XCTAssertTrue(_ value: Bool, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if !value { XCTFail(msg, file: file, line: line) }
}
func XCTAssertFalse(_ value: Bool, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if value { XCTFail(msg, file: file, line: line) }
}
func XCTAssertNil<T>(_ value: T?, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if value != nil { XCTFail(msg, file: file, line: line) }
}
func XCTAssertNotNil<T>(_ value: T?, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) {
    if value == nil { XCTFail(msg, file: file, line: line) }
}
func XCTUnwrap<T>(_ value: T?, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line) throws -> T {
    guard let value else { XCTFail(msg, file: file, line: line) }
    return value
}
func XCTAssertThrowsError<T>(_ expr: @autoclosure () throws -> T, _ msg: String = "", file: StaticString = #fileID, line: UInt = #line, _ inspect: (Error) -> Void = { _ in }) {
    do { _ = try expr(); XCTFail("Expected error. " + msg, file: file, line: line) } catch { inspect(error) }
}
