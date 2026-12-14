import XCTest
@testable import DaymarkCore

final class DaymarkLinkTests: XCTestCase {
    func testStableNavigationAndDraftLinks() throws {
        let id = UUID()
        let date = try XCTUnwrap(TaskCapture.date("2028-02-29", calendar: Calendar(identifier: .gregorian)))
        let cases: [DaymarkLink] = [.today, .planner(date), .capture("읽기 +Studio & 책 #proof ?!\nLine 2")]
        for link in cases + DaymarkLink.Kind.allCases.map({ DaymarkLink.record($0, id) }) {
            let url = try XCTUnwrap(URL(string: link.address))
            XCTAssertEqual(try DaymarkLink(url: url), link)
        }
    }

    func testRejectUnexpectedInputs() throws {
        let id = UUID().uuidString
        for raw in ["https://task/" + id, "daymark://task/abc", "daymark://task/" + id + "/other",
                    "daymark://note/" + id + "?delete=true", "daymark://task/" + id + "#extra",
                    "daymark://me@task/" + id, "daymark://today:90", "daymark://planner/2026-02-29",
                    "daymark://capture?text=test&text=old", "daymark://capture?text=a%00b",
                    "daymark://capture?text=%20", "daymark://capture?text=test&send=1",
                    "daymark://capture?text=" + String(repeating: "a", count: 5000),
                    "daymark://run/start", "daymark://schedule", "daymark://today/path"] {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertThrowsError(try DaymarkLink(url: url))
        }
    }

    func testSelectionPreviewPreservesTextAndValidWebsite() throws {
        let note = try DaymarkLink.note(from: "  사진 기록\nSecond line #archive  ")
        XCTAssertEqual(note.title, "사진 기록")
        XCTAssertEqual(note.body, "사진 기록\nSecond line #archive")
        XCTAssertNil(note.sourceURL)
        let website = try DaymarkLink.note(from: "https://example.org/notes?ref=abc")
        XCTAssertEqual(website.title, "example.org")
        XCTAssertEqual(website.sourceURL, "https://example.org/notes?ref=abc")
        XCTAssertNil(try DaymarkLink.note(from: "file:///private/tmp").sourceURL)
        XCTAssertThrowsError(try DaymarkLink.note(from: "   "))
    }
}
