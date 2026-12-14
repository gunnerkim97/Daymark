import XCTest
@testable import DaymarkCore

final class ReadingPackTests: XCTestCase {
    func testReaderHasOnlyExcerptsAndAliases() throws {
        let pick = "Café on the river  꽃집"
        var note = Note(title: "Confidential project", body: "Only this passage: \(pick).\nPrivate details")
        note.links = [UUID()]
        note.sourceURL = "https://example.com/private"
        let excerpt = try PackSource(note: note).pick(pick)
        let receipt = try PackReceipt(title: "Private edition", clips: [excerpt]).replacingAnswer("Secret [E1]")
        let bytes = try receipt.reader().encoded()
        let text = String(decoding: bytes, as: UTF8.self)
        for secret in [note.id.uuidString, note.title, "private", "confidential", "secret", "https:", "only this"] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains(secret))
        }
        let view = try ReadingPack.open(bytes, expected: ReadingPack.fingerprint(bytes))
        XCTAssertEqual(view.entries.map(\.text), [pick])
        XCTAssertEqual(view.find("cafe").map(\.id), ["E1"])
        XCTAssertEqual(view.find("꽃집").count, 1)
        XCTAssertTrue(view.find("Private").isEmpty)
    }

    func testStaleEvidenceAndCheckLabels() throws {
        var source = Note(title: "A", body: "Includes a line.")
        let clip = try PackSource(note: source).pick("a line")
        let receipt = try PackReceipt(title: "First", clips: [clip])
        let references = receipt.references(in: "See [E1] twice [E1] and [E2], [e1], [E01].")
        XCTAssertEqual(references.count, 4)
        XCTAssertEqual(references.first?.uses, 2)
        XCTAssertEqual(references.first?.clip, clip)
        XCTAssertTrue(references.dropFirst().allSatisfy { $0.clip == nil })
        XCTAssertEqual(clip.compare(PackSource(note: source)), .same)
        source.body += "\nAnd another."
        XCTAssertEqual(clip.compare(PackSource(note: source)), .retained)
        source.body = "The original passage was replaced."
        XCTAssertEqual(clip.compare(PackSource(note: source)), .removed)
        XCTAssertEqual(clip.compare(nil), .missing)
        XCTAssertEqual(try receipt.reader().entries.first?.text, "a line")
    }

    func testRefusesInventedDuplicateOrOversizeExcerpts() throws {
        let source = PackSource(task: WorkItem(title: "Hello"))
        let clip = try source.pick("Hello")
        XCTAssertThrowsError(try source.pick("hello"))
        XCTAssertThrowsError(try PackReceipt(title: "Set", clips: [clip, clip]))
        XCTAssertThrowsError(try ReadingPack([]))
        XCTAssertThrowsError(try ReadingPack([String(repeating: "가", count: 4_001)]))
        XCTAssertThrowsError(try ReadingPack(Array(repeating: "Lines", count: 49)))
        XCTAssertThrowsError(try ReadingPack(Array(repeating: String(repeating: "m", count: 11_000), count: 12)))
        let bytes = try ReadingPack(["a"]).encoded()
        XCTAssertThrowsError(try ReadingPack.open(bytes, expected: String(repeating: "a", count: 64)))
    }

    func testConcurrentReplyEditCannotReplaceOtherWork() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appendingPathComponent("test.sqlite"))
        let clip = try PackSource(note: Note(title: "A", body: "Only the passage")).pick("passage")
        let original = try PackReceipt(title: "Test", clips: [clip])
        try database.save(original)
        let second = try Database(url: database.url)
        try original.update(in: second, answer: "[E1] reply")
        XCTAssertThrowsError(try original.update(in: database, answer: "Conflicting text"))
        XCTAssertThrowsError(try original.update(in: database, answer: nil))
        let latest = try XCTUnwrap(database.get(PackReceipt.self, id: original.id))
        XCTAssertEqual(latest.answer, "[E1] reply")
        try latest.update(in: database, answer: nil)
        XCTAssertNil(try second.get(PackReceipt.self, id: original.id))
    }
}
