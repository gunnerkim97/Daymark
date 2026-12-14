import XCTest
@testable import DaymarkCore

final class BriefReviewTests: XCTestCase {
    let caption = "강가에서 보낸 하루 🌅"
    let credit = "Photo by Mina Park"
    let commitment = "We will deliver all prints by Friday."
    let criteria = "Korean caption\nPhotographer credit\nLink to the collection"
    let policy = BriefPolicy()

    func make(_ body: String, criteria: String? = nil, names: String = "") throws -> BriefReading {
        let requirements = try BriefReview.expand(criteria ?? self.criteria, deliverables: names)
        let brief = try BriefReview(title: "River portraits", draft: .written(body), requirements: requirements)
        return try XCTUnwrap(policy.resolve(brief))
    }

    func apply(_ initial: BriefReading, _ change: BriefRevision) throws -> BriefReading {
        try XCTUnwrap(policy.resolve(initial.applying(change)))
    }

    func occurrence(_ text: String, in item: BriefReading, last: Bool = false) throws -> NSRange {
        let body = try XCTUnwrap(item.text)
        let range = (body as NSString).range(of: text, options: last ? [.backwards, .literal] : .literal)
        XCTAssertNotEqual(range.location, NSNotFound)
        return range
    }

    func link(_ item: BriefReading, row: Int, text: String, last: Bool = false) throws -> BriefReading {
        try apply(item, .link(item.rows[row].id, range: occurrence(text, in: item, last: last)))
    }

    func testPortraitExampleAndAddedPromise() throws {
        let text = caption + ". " + credit + "."
        var item = try make(text)
        XCTAssertEqual(item.counts, BriefCounts(linked: 0, checked: 0, missing: 3))
        let ids = item.rows.map(\.id)
        XCTAssertEqual(item.suggestions(for: ids[0]).first?.hints.contains(.korean), true)
        XCTAssertEqual(item.suggestions(for: ids[1]).first?.hints.contains(.credit), true)
        XCTAssertTrue(item.suggestions(for: ids[2]).isEmpty)
        item = try link(item, row: 0, text: caption)
        item = try link(item, row: 1, text: credit)
        XCTAssertEqual(item.counts.checked, 0)
        item = try apply(item, .check(ids[0], note: "Compared with the printed label"))
        XCTAssertEqual(item.counts, BriefCounts(linked: 2, checked: 1, missing: 1))
        XCTAssertEqual(item.filtered(.missing).map(\.id), [ids[2]])
        XCTAssertEqual(item.filtered(.linked).map(\.id), [ids[0], ids[1]])
        XCTAssertEqual(item.filtered(.checked).map(\.id), [ids[0]])
        XCTAssertEqual(item.filtered(.awaiting).map(\.id), [ids[1]])
        XCTAssertThrowsError(try item.applying(.check(ids[2], note: "")))
        let ask = item.rows[2].requirement.suggestedQuestion
        item = try apply(item, .question(ids[2], text: ask))
        XCTAssertEqual(item.rows[2].requirement.question, ask)
        XCTAssertTrue(item.uncovered().isEmpty)
        item = try apply(item, .draft(.written(text + "\n" + commitment)))
        XCTAssertEqual(item.counts, BriefCounts(linked: 2, checked: 0, missing: 1))
        let extra = try XCTUnwrap(item.uncovered().first)
        XCTAssertEqual(extra.text, commitment)
        XCTAssertEqual(extra.line, 2)
        XCTAssertEqual(extra.hints, [.promise])
        let adopted = BriefRequirement(text: "Friday print delivery")
        item = try apply(item, .adopt(adopted, range: extra.range))
        XCTAssertTrue(item.uncovered().isEmpty)
        XCTAssertEqual(item.counts, BriefCounts(linked: 3, checked: 0, missing: 1))
        item = try apply(item, .question(ids[2], text: ""))
        XCTAssertNil(item.rows[2].requirement.question)
    }

    func testCorrectedCaptionNeverInheritsApproval() throws {
        var item = try make(caption + "\r\n" + credit)
        item = try link(item, row: 0, text: caption)
        item = try link(item, row: 1, text: credit)
        item = try apply(item, .check(item.rows[0].id, note: ""))
        let old = try XCTUnwrap(item.rows[0].passage)
        item = try apply(item, .draft(.written("바닷가에서 보낸 하루\r\n" + credit)))
        XCTAssertEqual(item.counts, BriefCounts(linked: 1, checked: 0, missing: 2))
        XCTAssertNil(item.quote(old))
        XCTAssertNil(item.rows[0].passage)
        XCTAssertEqual(item.rows[0].requirement.change, .changedDraft)
        XCTAssertEqual(item.rows[1].passage?.line, 2)
        XCTAssertEqual(item.review.draftNumber, 2)
    }

    func testNegativeContextAndNewDuplicateRequireReselection() throws {
        var item = try make("Approved\nPrint this")
        item = try link(item, row: 0, text: "Approved")
        let negated = try apply(item, .draft(.written("Not Approved\nPrint this")))
        XCTAssertEqual(negated.counts.linked, 0)
        let repeated = try apply(item, .draft(.written("Approved\nApproved\nPrint this")))
        XCTAssertEqual(repeated.counts.linked, 0)
        let moved = try apply(item, .draft(.written("Print this\nApproved")))
        XCTAssertEqual(moved.rows[0].passage?.range, NSRange(location: 11, length: 8))
        XCTAssertNotEqual(moved.rows[0].passage?.id, item.rows[0].passage?.id)
    }

    func testFourNamedDeliveriesCannotBorrowOneCaption() throws {
        var item = try make(caption + "\n" + caption, criteria: "Caption", names: "Mina\nSora\nJin\nJae")
        XCTAssertEqual(item.groups.map(\.name), ["Mina", "Sora", "Jin", "Jae"])
        item = try link(item, row: 0, text: caption)
        XCTAssertThrowsError(try link(item, row: 1, text: caption))
        XCTAssertThrowsError(try link(item, row: 1, text: "하루"))
        XCTAssertThrowsError(try item.applying(.check(item.rows[0].id, note: "  ")))
        item = try apply(item, .check(item.rows[0].id, note: "Compared the first placement"))
        XCTAssertEqual(item.counts, BriefCounts(linked: 1, checked: 1, missing: 3))
        item = try link(item, row: 1, text: caption, last: true)
        XCTAssertEqual(item.rows[1].passage?.line, 2)
        XCTAssertEqual(item.counts, BriefCounts(linked: 2, checked: 1, missing: 2))
        XCTAssertEqual(item.filtered(.missing, group: item.groups[2].id).map(\.id), [item.rows[2].id])
        item = try apply(item, .draft(.written("More text\n" + item.text!)))
        XCTAssertEqual(item.rows[1].requirement.change, .ambiguous)
        XCTAssertEqual(item.counts.missing, 4)
    }

    func testDuplicateRangesSharedClaimsAndCopiedInstructions() throws {
        var item = try make("KOREAN caption.\nABABA")
        let ids = item.rows.map(\.id)
        XCTAssertEqual(item.suggestions(for: ids[0]).first?.hints, [.copy])
        item = try link(item, row: 0, text: "KOREAN caption.")
        XCTAssertEqual(item.rows[0].passage?.copied, true)
        XCTAssertThrowsError(try item.applying(.check(ids[0], note: "")))
        item = try apply(item, .check(ids[0], note: "Exact label requested"))
        item = try link(item, row: 1, text: "caption")
        XCTAssertEqual(item.rows[0].requirement.change, .shared)
        XCTAssertTrue(item.rows[0].shared && item.rows[1].shared)
        XCTAssertEqual(item.counts.checked, 0)
        XCTAssertThrowsError(try item.applying(.check(ids[1], note: "")))
        item = try apply(item, .unlink(ids[0]))
        XCTAssertFalse(item.rows[1].shared)
        item = try link(item, row: 2, text: "ABA")
        XCTAssertEqual(item.rows[2].passage?.repeated, true)
    }

    func testExactByteSearchAcrossOffsetsAndOverlappingEmoji() throws {
        let repeated = "🌕🌕"
        let draft = "한글 Café 🐱‍👓\n🌕🌕🌕\r\nCafe\u{301}\n작가"
        let index = BriefIndex(draft)
        XCTAssertNil(index.match(""))
        let first = try XCTUnwrap(index.match(repeated))
        XCTAssertTrue(first.repeated)
        XCTAssertEqual(first.first, (draft as NSString).range(of: repeated, options: .literal))
        for text in ["Cafe\u{301}", "Café", "작가", "👓", "🌕\r\nCafe\u{301}"] {
            let result = try XCTUnwrap(index.match(text))
            XCTAssertEqual(result.first, (draft as NSString).range(of: text, options: .literal))
            XCTAssertFalse(result.repeated)
        }
        let moved = try link(make(draft), row: 0, text: "작가")
        let revised = try apply(moved, .draft(.written("🌅\n" + draft)))
        XCTAssertEqual(revised.rows[0].passage?.range, try occurrence("작가", in: revised))
    }

    func testKoreanQuestionAndPromiseCuesStayLocalAndUnverified() throws {
        let text = "자료는 내일 보내드릴게요.\nWe intend to deliver.\nA portrait of Will."
        let reading = try make(text, criteria: "인쇄물 전달 일정")
        let proposal = reading.rows[0].requirement.suggestedQuestion
        XCTAssertTrue(proposal.contains("인쇄물 전달 일정"))
        XCTAssertTrue(proposal.contains("알려 주시겠어요?"))
        XCTAssertNil(reading.rows[0].requirement.question)
        XCTAssertEqual(reading.uncovered().filter { $0.hints.contains(.promise) }.map(\.line), [1, 2])
        XCTAssertEqual(reading.counts, BriefCounts(linked: 0, checked: 0, missing: 1))
    }

    func testUTF16GraphemeBoundariesAndMultilineSelections() throws {
        let family = "👩🏽‍🎨"
        let accented = "Cafe\u{301}"
        let multi = "\(family) \(accented)\r\n가나다"
        var item = try make("Title\r\n\(multi)\nKorean")
        let span = try occurrence(multi, in: item)
        XCTAssertThrowsError(try item.selection(NSRange(location: span.location, length: 1), for: item.rows[0].id))
        XCTAssertThrowsError(try item.selection(NSRange(location: span.location, length: 2), for: item.rows[0].id))
        let accent = try occurrence(accented, in: item)
        XCTAssertThrowsError(try item.selection(NSRange(location: accent.location, length: 4), for: item.rows[0].id))
        for range in [NSRange(location: Int.max, length: Int.max), NSRange(location: 0, length: -1),
                      NSRange(location: 6, length: 0), NSRange(location: -1, length: 3), NSRange(location: 5, length: 2)] {
            XCTAssertThrowsError(try item.selection(range, for: item.rows[0].id))
        }
        item = try link(item, row: 0, text: multi)
        let passage = try XCTUnwrap(item.rows[0].passage)
        XCTAssertEqual(passage.range, span)
        XCTAssertEqual(passage.location, "Lines 2–3")
        let exact = try XCTUnwrap(item.quote(passage))
        XCTAssertTrue(exact.utf8.elementsEqual(multi.utf8))
        item = try apply(item, .draft(.written(item.text!.precomposedStringWithCanonicalMapping)))
        XCTAssertNil(item.rows[0].passage)
    }

    func testReorderWithinNamedDeliveryKeepsTheSelectedSubset() throws {
        var item = try make(caption, names: "Harbor\nPier")
        let group = try XCTUnwrap(item.groups.first)
        let ids = Set(item.filtered(.all, group: group.id).map(\.id))
        item = try apply(item, .move(group.anchor, to: 1))
        let same = try XCTUnwrap(item.group(containing: group.anchor))
        XCTAssertNotEqual(same.anchor, group.anchor)
        XCTAssertEqual(Set(item.filtered(.all, group: same.id).map(\.id)), ids)
        XCTAssertEqual(item.groups.map(\.counts.missing), [3, 3])
    }

    func testMixedLanguageOffsetsPreserveExactLocationsAfterReorder() throws {
        let parts = ["👩🏽‍🎨 첫 번째", "한글 e\u{301}", "국립박물관 📷", "A caption in English"]
        for (index, target) in parts.enumerated() {
            let text = parts.joined(separator: "\r\n")
            var item = try make(text, criteria: "Caption")
            item = try link(item, row: 0, text: target)
            let first = try XCTUnwrap(item.rows[0].passage)
            XCTAssertEqual(first.line, index + 1)
            let swapped = parts.reversed().joined(separator: "\r\n")
            item = try apply(item, .draft(.written(swapped)))
            let moved = try XCTUnwrap(item.rows[0].passage)
            XCTAssertEqual(moved.line, parts.count - index)
            XCTAssertEqual(moved.range, try occurrence(target, in: item))
            XCTAssertEqual(moved.digest, first.digest)
            XCTAssertNil(item.quote(first))
            XCTAssertTrue(try XCTUnwrap(item.quote(moved)).utf8.elementsEqual(target.utf8))
        }
    }

    func testVeryLongSelectionAndPartialSentenceRemainReviewable() throws {
        let phrase = String(repeating: "Z", count: 4_801)
        let long = try make(phrase)
        XCTAssertThrowsError(try long.selection(NSRange(location: 0, length: 4_801), for: long.rows[0].id))
        let first = try long.selection(NSRange(location: 0, length: 4_800), for: long.rows[0].id)
        XCTAssertEqual(first.passage?.repeated, true)
        var item = try make("Front \(credit) and we will deliver by Friday.")
        item = try link(item, row: 0, text: credit)
        let extra = item.uncovered()
        XCTAssertEqual(extra.map(\.text), ["Front", "and we will deliver by Friday."])
        XCTAssertEqual(extra.last?.hints, [.promise])
        XCTAssertEqual(extra.last?.range, try occurrence("and we will deliver by Friday.", in: item))
    }

    func testRepeatedRequirementExpansionAndLimits() throws {
        let lines = "- [x] Korean caption\r\n2. Add a credit\n• Link\n\n"
        let names = "Portrait 1\nPortrait 2"
        let rows = try BriefReview.expand(lines, deliverables: names)
        XCTAssertEqual(rows.map(\.text), ["Korean caption", "Add a credit", "Link", "Korean caption", "Add a credit", "Link"])
        XCTAssertTrue(rows.allSatisfy { $0.passage == nil && $0.check == nil })
        XCTAssertThrowsError(try BriefReview.expand("Link\n link\t"))
        XCTAssertThrowsError(try BriefReview.expand("Name", deliverables: "Café\nCafe\u{301}"))
        XCTAssertThrowsError(try BriefReview.expand("\n\n"))
        XCTAssertThrowsError(try BriefReview.expand("Name", deliverables: String(repeating: "A\n", count: 241)))
        XCTAssertThrowsError(try BriefReview.expand(String(repeating: "x", count: 501)))
        XCTAssertThrowsError(try make(String(repeating: "🌏", count: 60_001)))
        XCTAssertThrowsError(try make("Draft", criteria: "x\0y"))
    }

    func testEditMoveReopenAndRemove() throws {
        var item = try make(caption)
        let id = item.rows[0].id
        item = try link(item, row: 0, text: caption)
        item = try apply(item, .check(id, note: ""))
        let check = item.rows[0].check
        item = try apply(item, .move(id, to: 2))
        XCTAssertEqual(item.rows[2].check, check)
        item = try apply(item, .reopen(id))
        XCTAssertNil(item.rows[2].check)
        XCTAssertNotNil(item.rows[2].passage)
        item = try apply(item, .edit(id, text: "Korean caption", deliverable: "Print"))
        XCTAssertNil(item.rows[2].passage)
        XCTAssertEqual(item.rows[2].requirement.change, .edited)
        item = try apply(item, .add(BriefReview.expand("Alt text")))
        XCTAssertEqual(item.rows.last?.requirement.change, .added)
        XCTAssertThrowsError(try item.applying(.add(BriefReview.expand("Alt text"))))
        XCTAssertThrowsError(try item.applying(.move(id, to: 4)))
        item = try apply(item, .remove(id))
        XCTAssertEqual(item.counts.missing, 3)
        XCTAssertThrowsError(try item.applying(.unlink(id)))
        let single = try make("Short draft", criteria: "One")
        XCTAssertThrowsError(try single.applying(.remove(single.rows[0].id)))
    }

    func testSuggestionsAreSpecificRangesAndNeverAffectCounts() throws {
        let url = "https://example.org/portraits/24"
        let body = "Portfolio. \(url).\n사진: 최민아\n확인 후 보내겠습니다."
        let item = try make(body)
        let link = try XCTUnwrap(item.suggestions(for: item.rows[2].id).first)
        XCTAssertEqual(link.text, url)
        XCTAssertEqual(link.range, try occurrence(url, in: item))
        XCTAssertTrue(link.hints.contains(.url))
        XCTAssertTrue(item.suggestions(for: item.rows[1].id).first?.hints.contains(.credit) == true)
        XCTAssertTrue(item.uncovered().contains { $0.hints.contains(.promise) })
        XCTAssertEqual(item.counts.missing, 3)
    }
}
