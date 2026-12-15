import XCTest
@testable import DaymarkCore

final class KeyboardLayoutRecoveryTests: XCTestCase {
    private typealias Layout = KeyboardLayoutRecovery

    func testPhysicalKeysAndShift() {
        for (text, hangul) in [
            ("Rk", "까"), ("rhk", "과"), ("rkqt", "값"), ("dkssud", "안녕"), ("gksrmf", "한글"),
            ("enqjftlr", "두벌식"), ("Qk Wk Ek Rk Tj dO dP", "빠 짜 따 까 써 얘 예"),
            ("dhk dho dhl dnj dnp dnl dml", "와 왜 외 워 웨 위 의")
        ] {
            XCTAssertEqual(Layout.convert(text, to: .korean), hangul, text)
            XCTAssertEqual(Layout.convert(hangul, to: .english), text, hangul)
        }
        // D and K do not have separate shifted positions on 두벌식.
        XCTAssertEqual(Layout.convert("DK", to: .korean), "아")
        XCTAssertEqual(Layout.convert("아", to: .english), "dk")
        XCTAssertEqual(Layout.convert("ㅗ디ㅣㅐ ㅅㄷㄴㅅ", to: .english), "hello test")
    }

    func testResyllabificationAndComplexFinals() {
        for (keys, text) in [
            ("rksk", "가나"), ("rkRk", "가까"), ("rkqt", "값"), ("rkqtk", "갑사"),
            ("rkqtdl", "값이"), ("qkfrdk", "밝아"), ("dkswdk", "앉아"), ("dlfrdj", "읽어"),
            ("djqtek", "없다"), ("gkrry", "학교"), ("dkssudgktpdy", "안녕하세요")
        ] {
            XCTAssertEqual(Layout.convert(keys, to: .korean), text, keys)
            XCTAssertEqual(Layout.convert(text, to: .english), keys, text)
        }
        let all = (0xAC00...0xD7A3).compactMap(Unicode.Scalar.init).map(String.init).joined(separator: " ")
        XCTAssertEqual(Layout.convert(Layout.convert(all, to: .english), to: .korean), all)
    }

    func testMixedScriptsCasePunctuationAndEmoji() {
        let phrase = "한글  dkssud! 🧑🏽‍🎨 (rhk)\n123, 日本語"
        XCTAssertEqual(Layout.convert(phrase, to: .korean), "한글  안녕! 🧑🏽‍🎨 (과)\n123, 日本語")
        XCTAssertEqual(Layout.convert("Hello, ㅗ디ㅣㅐ! 😀", to: .english), "Hello, hello! 😀")
        XCTAssertEqual(Layout.convert("한글".decomposedStringWithCanonicalMapping, to: .english), "gksrmf")
        let accent = "e\u{301}"
        XCTAssertEqual(Array(Layout.convert(accent, to: .korean).utf8), Array(accent.utf8))
        XCTAssertEqual(Layout.convert("", to: .korean), "")
        XCTAssertEqual(Layout.convert("", to: .english), "")
    }

    func testChangeOnlyChosenRunAndRejectStaleUndo() throws {
        let side = "사진".decomposedStringWithCanonicalMapping
        let original = side + "  dkssud,  dkssud. 🪴 " + side
        let matches = Layout.suggestions(for: original).filter { $0.source == "dkssud" }
        XCTAssertEqual(matches.count, 2)
        let first = try XCTUnwrap(matches.first)
        let second = try XCTUnwrap(matches.last)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(second.direction, .korean)
        XCTAssertEqual(second.replacement, "안녕")
        let result = try XCTUnwrap(second.applying(to: original))
        XCTAssertEqual(Array(result.utf8), Array((side + "  dkssud,  안녕. 🪴 " + side).utf8))
        XCTAssertEqual(Array(try XCTUnwrap(second.restoring(result)).utf8), Array(original.utf8))
        XCTAssertNil(second.applying(to: original.precomposedStringWithCanonicalMapping))
        XCTAssertNil(second.restoring(result + "!"))
        XCTAssertNil(second.restoring(result.precomposedStringWithCanonicalMapping))
        let reverse = try XCTUnwrap(Layout.suggestions(for: "ㅗ디ㅣㅐ").first)
        XCTAssertEqual(reverse.direction, .english)
        XCTAssertEqual(reverse.result, "hello")
    }

    func testSuggestionsRespectProtectedTokensAndLimits() throws {
        let url = "https://example.test/dkssud?q=gksrmf"
        let line = "Review dkssud by Friday  " + url
        let change = try XCTUnwrap(Layout.suggestions(for: line).first)
        XCTAssertEqual(change.result, "Review 안녕 by Friday  " + url)
        XCTAssertEqual(Layout.suggestions(for: "(dkssud)!").first?.result, "(안녕)!")
        for protected in [
            "URL CSS GKSrmf GitHub macOS", "dkssud@example.org", "gksrmf.example",
            "dkssud.txt", "a/dkssud", "dkssud_name", "x=gksrmf", "call(dkssud)",
            "\u{60}code gksrmf\u{60}", "#dkssud", "+dkssud", "+\"사진 일기\"",
            "+\" 사진 일기 \"", "call(dkssud);"
        ] {
            XCTAssertTrue(Layout.suggestions(for: protected).isEmpty, protected)
        }
        XCTAssertTrue(Layout.suggestions(for: "dkssud", limit: 0).isEmpty)
        XCTAssertTrue(Layout.suggestions(for: "dkssud", limit: -2).isEmpty)
        XCTAssertEqual(Layout.suggestions(for: "dkssud gksrmf", limit: 1).count, 1)
        XCTAssertTrue(Layout.suggestions(for: String(repeating: "dkssud ", count: 5000)).isEmpty)
    }
}
