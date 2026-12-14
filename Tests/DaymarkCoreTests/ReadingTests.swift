import XCTest
@testable import DaymarkCore

final class ReadingTests: XCTestCase {
    func testSegmentsAnswersWithoutTreatingTimesOrTagsAsListMarkup() {
        let text = """
        검토 #studio
        1.5 kg at 14:30

        ## Print pass
        1) Choose **one** photograph
          - [x] Make a proof
            - [ ] Check crop
        * Ask the editor
        ---
        > Keep the original.
        > Don’t edit it.

        [1] River study
        """
        let parsed = ReadingDocument(text: text)
        XCTAssertFalse(parsed.requiresSource)
        XCTAssertEqual(parsed.blocks, [
            .paragraph("검토 #studio\n1.5 kg at 14:30"),
            .heading(level: 2, text: "Print pass"),
            .item(.number("1"), text: "Choose **one** photograph", depth: 0),
            .item(.check(true), text: "Make a proof", depth: 1),
            .item(.check(false), text: "Check crop", depth: 2),
            .item(.list, text: "Ask the editor", depth: 0), .divider,
            .quote("Keep the original.\nDon’t edit it."),
            .item(.reference("[1]"), text: "River study", depth: 0)
        ])
    }

    func testFencesKeepRawLineEndingsIndentationAndShorterInteriorMarkers() {
        let code = "\tlet s = \"테스트\"  \r\n\r\n```\r\n  # Keep   \r\n"
        let source = "````swift title\r\n" + code + "````\r\n\n~~~\n- [ ] unfinished"
        let blocks = ReadingDocument(text: source).blocks
        XCTAssertEqual(blocks, [.code(language: "swift", body: code),
                                .code(language: nil, body: "- [ ] unfinished")])
        XCTAssertEqual(ReadingDocument(text: "```").blocks, [.code(language: nil, body: "")])
    }

    func testCitationsBindOnlyTheirOwnAdjacentWebsite() throws {
        let source = """
        ## Sources
        [1] First paper
        https://example.org/first?q=source

        [2] Local excerpt
        [3] Another source
        file:///tmp/local
        """
        let site = try XCTUnwrap(URL(string: "https://example.org/first?q=source"))
        XCTAssertEqual(ReadingDocument(text: source).blocks, [
            .heading(level: 2, text: "Sources"),
            .citation(number: "[1]", title: "First paper", website: site),
            .item(.reference("[2]"), text: "Local excerpt", depth: 0),
            .item(.reference("[3]"), text: "Another source", depth: 0),
            .paragraph("file:///tmp/local")
        ])
    }

    func testTablesRequireMatchingColumnsAndPreserveEscapes() {
        let text = """
        Book | Count | Notes
        :--- | ---: | :---:
        Page 1 | 10 | a\\|b
        Page 2 | 8 | `a|b`
        trailing | text
        """
        XCTAssertEqual(ReadingDocument(text: text).blocks, [
            .table(header: ["Book", "Count", "Notes"],
                   rows: [["Page 1", "10", "a|b"], ["Page 2", "8", "`a|b`"]]),
            .paragraph("trailing | text")
        ])
        let invalid = "| Stock | Weight |\n| --- |\n| A | 90 |"
        XCTAssertEqual(ReadingDocument(text: invalid).blocks, [.paragraph(invalid)])
        let valid = "| Stock | Weight |\n| --- | --- |\n| Paper | |"
        XCTAssertEqual(ReadingDocument(text: valid).blocks, [
            .table(header: ["Stock", "Weight"], rows: [["Paper", ""]])
        ])
    }

    func testInlineFormattingPreservesUnknownReferencesAndLiteralCode() throws {
        let line = "**record** [[강변]] and ==important== `[[hidden]]`"
        let spans = ReadingDocument(text: line).spans(for: line)
        XCTAssertTrue(spans.contains { $0.text == "record" && $0.intent.contains(.stronglyEmphasized) })
        XCTAssertTrue(spans.contains { $0.text == "important" && $0.highlighted })
        XCTAssertTrue(spans.contains { $0.destination == .note("강변") && $0.text == "[[강변]]" })
        XCTAssertTrue(spans.contains { $0.text == "[[hidden]]" && $0.intent.contains(.code) && $0.destination == nil })
    }

    func testOnlyReviewableWebDestinationsCanBeRouted() throws {
        let parse = """
        [good](https://example.org/paper) ![no image](https://example.org/tracker.png)
        [file](file:///tmp/fixture) [script](javascript:alert) [custom](daymark-reading://entry/0)
        [confusing](https://trusted.example@other.example) <img src="https://example.org/pixel">
        """
        let spans = ReadingDocument(text: parse).spans(for: parse)
        XCTAssertEqual(spans.compactMap(\.destination), [.website(try XCTUnwrap(URL(string: "https://example.org/paper")))])
        XCTAssertTrue(spans.contains { $0.text.contains("no image") && $0.destination == nil })
    }

    func testLimitsFallBackWithoutDroppingSourceOrSplittingGraphemes() {
        let large = String(repeating: "안녕 🧑🏽‍💻 e\u{301}\r\n", count: 8000)
        XCTAssertTrue(ReadingDocument(text: large).requiresSource)
        XCTAssertTrue(ReadingDocument(text: String(repeating: "- one\n", count: 250)).requiresSource)
        XCTAssertTrue(ReadingDocument(text: "|A|B|\n|---|---|\n" + String(repeating: "|a|b|\n", count: 200)).requiresSource)
        let different = large + String(repeating: "é", count: 18_000)
        var tail = different[...]
        var combined = ""
        while !tail.isEmpty {
            let slice = ReadingDocument.sourcePage(tail)
            XCTAssertFalse(slice.isEmpty)
            XCTAssertLessThanOrEqual(slice.utf8.count, 16_450)
            combined += slice
            tail = tail[slice.endIndex...]
        }
        XCTAssertEqual(Array(combined.utf8), Array(different.utf8))
    }
}
