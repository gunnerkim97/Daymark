import XCTest
@testable import DaymarkCore

final class FigureTests: XCTestCase {
    private var printOrder: FigureComparison {
        get throws {
            try FigureComparison(title: "Print order", original: "초판 2만 5천 부\n재판 3,000부\n선반 80 cm",
                                 draft: "First printing 2,500 copies\nReprint 3,000 copies\nShelf 800 mm")
        }
    }

    private func store() throws -> FigureService {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return FigureService(database: try Database(url: url.appendingPathComponent("Figures.sqlite")))
    }

    func testPrintOrderSeparatesUnitApprovalFromReview() throws {
        let start = try printOrder
        XCTAssertEqual(start.counts.manual, 2)
        XCTAssertEqual(start.translationChoices, [.copies])
        XCTAssertEqual(start.rows[0].result, .approval(.copies))
        XCTAssertThrowsError(try start.check(start.rows[0].id))
        let approved = try start.approve(.copies, enabled: true)
        XCTAssertEqual(approved.rows.map(\.result), [.different(.copies, shortBy: true, difference: 22_500), .same, .same])
        XCTAssertEqual(approved.counts.pending, 3)
        XCTAssertEqual(approved.rows[0].original?.amount?.arithmetic, "2 × 10,000 + 5 × 1,000 = 25,000 부")
        XCTAssertEqual(approved.rows[2].original?.amount?.arithmetic, "80 × 10 = 800 mm")
        XCTAssertThrowsError(try approved.check(approved.rows[0].id))
        let saved = try approved.check(approved.rows[1].id).check(approved.rows[2].id)
        let revoked = try saved.approve(.copies, enabled: false)
        XCTAssertEqual(revoked.counts.checked, 1)
        XCTAssertTrue(revoked.rows[2].checked)
        XCTAssertFalse(revoked.rows[1].checked)
        XCTAssertEqual(revoked.rows[1].result, .approval(.copies))
        XCTAssertTrue(revoked.rows[1].explicit)
        XCTAssertThrowsError(try revoked.approve(.length, enabled: true))
        XCTAssertThrowsError(try revoked.approve(.people, enabled: true))
    }

    func testReorderedFiguresNeedAnExplicitPairAndCannotStealAReview() throws {
        var read = try FigureComparison(title: "Orders", original: "초판 30부\n추가 70부", draft: "Extra 70 copies\nFirst 30 copies")
        read = try read.approve(.copies, enabled: true)
        XCTAssertEqual(read.counts.different, 2)
        XCTAssertEqual(read.rows[0].alternatives, [1])
        XCTAssertEqual(read.rows[1].alternatives, [0])
        read = try read.pair(original: 0, draft: 1)
        XCTAssertEqual(read.counts.different, 0)
        XCTAssertTrue(read.rows[0].explicit)
        XCTAssertFalse(read.rows[1].explicit)
        XCTAssertEqual(read.counts.checked, 0)
        XCTAssertEqual(read.rows[1].draft?.literal, "70 copies")
        XCTAssertThrowsError(try read.pair(original: 1, draft: 1))
        read = try read.check(read.rows[0].id)
        XCTAssertEqual(read.counts.checked, 1)
        XCTAssertThrowsError(try read.separate(read.rows[0].id))
        XCTAssertThrowsError(try read.release(read.rows[0].id))
        let open = try read.reopen(read.rows[0].id)
        let separated = try open.separate(open.rows[0].id)
        XCTAssertEqual(separated.counts.unmatched, 2)
        XCTAssertEqual(separated.counts.checked, 0)
        let again = try separated.pair(original: 0, draft: 1)
        XCTAssertEqual(again.rows.map(\.id), read.rows.map(\.id))
    }

    func testRepeatedQuantityKeepsIndependentOffsetsAndReview() throws {
        let passage = "👩🏽‍💻 초판 3부, 추가 3부\r\n서울 3부"
        let initial = try FigureComparison(title: "Orders", original: passage, draft: "3부\n3부")
        XCTAssertEqual(initial.original.items.map(\.line), [1, 1, 2])
        XCTAssertEqual(initial.rows.map(\.repeated), [true, true, true])
        let last = try XCTUnwrap(initial.original.items.last)
        let text = try initial.original.replacing(last, with: "9부")
        XCTAssertEqual(text, "👩🏽‍💻 초판 3부, 추가 3부\r\n서울 9부")
        XCTAssertEqual(initial.original.occurrence(at: last.range)?.id, 2)
        XCTAssertNil(initial.original.occurrence(at: NSRange(location: 0, length: passage.utf16.count)))
        XCTAssertNil(initial.original.occurrence(at: NSRange(location: NSNotFound, length: Int.max)))
        let checked = try initial.check(initial.rows[0].id)
        XCTAssertEqual(checked.counts.checked, 1)
        XCTAssertFalse(checked.rows[1].checked)
        XCTAssertEqual(checked.rows[2].result, .missing)
        XCTAssertThrowsError(try checked.check(checked.rows[2].id))
        let excused = try checked.check(checked.rows[2].id, note: "This customer receives the Korean edition only.")
        XCTAssertEqual(excused.rows[2].result, .missing)
        XCTAssertEqual(excused.counts.unmatched, 0)
        XCTAssertEqual(excused.counts.checked, 2)
    }

    func testUniqueUnchangedLinesMoveAndChangedOrRepeatedLinesReopen() throws {
        let source = "초판 20부\n재판 3부\n재판 3부\n폭 8 cm"
        let target = "First 20부\nSecond 3부\nThird 3부\nWidth 80 mm"
        var review = try FigureComparison(title: "Example", original: source, draft: target)
        for row in review.rows { review = try review.check(row.id) }
        XCTAssertEqual(review.counts.checked, 4)
        let edited = try review.revise(title: "Example", original: "폭 8 cm\n초판 22부\n재판 3부\n재판 3부", draft: target)
        XCTAssertEqual(edited.counts.checked, 1)
        XCTAssertEqual(edited.rows[0].id, .init(original: 0, draft: 3))
        XCTAssertTrue(edited.rows[0].checked)
        XCTAssertEqual(edited.rows[1].result, .different(.copies, shortBy: true, difference: 2))
        let renamed = try review.revise(title: "New name", original: source, draft: target)
        XCTAssertEqual(renamed.counts.checked, 4)
    }

    func testCanonicallyEqualSpellingWithDifferentBytesReopens() throws {
        let old = "초판 2만부"
        let fresh = old.decomposedStringWithCanonicalMapping
        XCTAssertEqual(old, fresh)
        XCTAssertFalse(old.utf8.elementsEqual(fresh.utf8))
        var read = try FigureComparison(title: "Name", original: old, draft: "20,000부")
        read = try read.check(read.rows[0].id)
        let next = try read.revise(title: "Name", original: fresh, draft: read.draft.text)
        XCTAssertEqual(next.rows[0].result, .same)
        XCTAssertEqual(next.counts.checked, 0)
        XCTAssertFalse(next.rows[0].explicit)
        XCTAssertNotEqual(read.review.textVersion, next.review.textVersion)
        XCTAssertTrue(next.original.items[0].literal.utf8.elementsEqual("2만부".decomposedStringWithCanonicalMapping.utf8))
    }

    func testManualCheckDoesNotImplyArithmeticAgreement() throws {
        var read = try FigureComparison(title: "Change", original: "1 cm\n3 kg\n3 to 5 m\n4 copies", draft: "15 mm\n3 m\n4 m")
        XCTAssertEqual(read.rows[0].result, .different(.length, shortBy: false, difference: 5))
        XCTAssertEqual(read.rows[1].result, .unitMismatch)
        XCTAssertEqual(read.rows[2].result, .manual)
        XCTAssertEqual(read.rows[3].result, .missing)
        let prior = read.rows.map(\.result)
        for row in read.rows {
            XCTAssertThrowsError(try read.check(row.id, note: " \n"))
            read = try read.check(row.id, note: "The editor confirmed this exception.")
        }
        XCTAssertEqual(read.rows.map(\.result), prior)
        XCTAssertEqual(read.counts.checked, 4)
        XCTAssertEqual(read.counts.pending, 0)
        let reopened = try read.reopen(read.rows[1].id)
        XCTAssertEqual(reopened.rows[1].note, "")
        XCTAssertEqual(reopened.counts.manual, 1)
    }

    func testIntegerLimitsAreExactAndNoByteIsLostInArithmetic() throws {
        let max = "18,446,744,073,709,551,615"
        let exact = try FigureComparison(title: "Large", original: "\(max) mm", draft: "0 cm")
        XCTAssertEqual(exact.rows[0].result, .different(.length, shortBy: true, difference: .max))
        XCTAssertEqual(exact.original.items[0].amount?.formatted, "\(max) mm")
        let values = ["18446744073709551616 mm", "\(max) cm", "1844674407370955만 2천 부",
                      "1844674407370955만 1616 부"]
        for sample in values {
            XCTAssertNil(try FigurePassage(sample).items[0].amount, sample)
        }
        let carry = try FigurePassage("1844674407370955만 1615 부")
        XCTAssertEqual(carry.items.first?.amount?.value, UInt64.max)
    }

    func testUnsafeNotationNeverCertifiesAnExtractedPart() throws {
        let cases = [
            "3 to 5 mm", "3mm–5mm", "3 X 5 cm", "−5 mm", "+4 mm", "2 ± 4 m", "2,5 cm",
            "2024-03-05", "12:30", "1/3 m", "3.5 kg", "1.200.000 cm", "1 000 mm", "0,005 kg",
            "3.1만부", "3,00부", "3십부", "3만자", "2천만 부", "3만5만부", "3천5만부", "2만 50천 부",
            "98%", "3 mm²", "2mm/sec", "2 kg per box", "1e3 mm", "1,25,000 mm", "3백만 부", "about 20 copies",
            "약 20부", "20부 이상", "A3 mm", "3 mL", "3Ｍ", "４０ cm", "3\u{200b}00 cm", "3\u{202e} mm", "٣٠٠ g"
        ]
        for sample in cases {
            let parsed = try FigurePassage(sample)
            XCTAssertFalse(parsed.items.isEmpty, sample)
            for item in parsed.items {
                XCTAssertNil(item.amount, sample)
                XCTAssertNotNil(item.caution, sample)
            }
        }
    }

    func testLengthWeightCountsAndGroupBoundaries() throws {
        let pairs = [
            ("2만5천부를", "25,000 copies", FigureUnit.copies),
            ("4억 3만 2천 15장", "400,032,015 sheets", .sheets),
            ("3천 500명", "3,500 people", .people),
            ("2쪽", "2 pages", .pages),
            ("1개", "1 piece", .pieces),
            ("1 thousand mm", "1 m", .length),
            ("1 million g", "1,000 kg", .weight),
            ("1 km", "1,000,000 mm", .length)
        ]
        for (a, b, unit) in pairs {
            var value = try FigureComparison(title: "Pair", original: a, draft: b)
            if unit.translation != nil { value = try value.approve(unit, enabled: true) }
            XCTAssertEqual(value.rows.map(\.result), [.same], a)
            XCTAssertEqual(value.counts.checked, 0)
        }
    }

    func testMissingCounterpartCannotRetainItsCheckWhenNewNumberArrives() throws {
        var value = try FigureComparison(title: "Appendix", original: "800 cm", draft: "")
        value = try value.check(value.rows[0].id, note: "Omit during layout.")
        let next = try value.revise(title: value.review.title, original: value.original.text, draft: "8 m")
        XCTAssertEqual(next.rows.first?.result, .same)
        XCTAssertEqual(next.counts.checked, 0)
        XCTAssertEqual(next.counts.unmatched, 0)
    }

    func testValidationAndInputBoundsBeforeAnySave() throws {
        XCTAssertThrowsError(try FigureComparison(title: " ", original: "10 mm", draft: ""))
        XCTAssertThrowsError(try FigureComparison(title: "Empty", original: "no digits", draft: ""))
        XCTAssertThrowsError(try FigurePassage(String(repeating: "1 cm\n", count: 161)))
        XCTAssertThrowsError(try FigurePassage(String(repeating: "a", count: 12_001)))
        XCTAssertThrowsError(try FigurePassage("3\u{0}mm"))
        let sample = try printOrder
        XCTAssertThrowsError(try sample.pair(original: -1, draft: 0))
        XCTAssertThrowsError(try sample.pair(original: 0, draft: 9))
        XCTAssertThrowsError(try sample.check(sample.rows[0].id, note: String(repeating: "q", count: 501)))
        let link = FigureDecision(address: sample.rows[0].id, confirmed: true, note: "")
        let inconsistent = FigureReview(title: "Unchecked", original: sample.original.text, draft: sample.draft.text,
                                        approvals: [], decisions: [link], now: Date())
        XCTAssertThrowsError(try FigureComparison(inconsistent))
        let repeated = FigureReview(title: "Duplicate", original: "1 cm", draft: "10 mm",
                                   approvals: [], decisions: [link, link], now: Date())
        XCTAssertThrowsError(try FigureComparison(repeated))
    }

    func testSavedReviewSurvivesBackupWithoutJoiningPortableArchive() throws {
        let api = try store()
        var sample = try printOrder.approve(.copies, enabled: true)
        sample = try sample.check(sample.rows[1].id)
        try api.save(sample, replacing: nil)
        XCTAssertThrowsError(try api.save(sample, replacing: nil))
        XCTAssertEqual(try api.load(sample.review.id).rows, sample.rows)
        let backup = api.database.url.deletingLastPathComponent().appendingPathComponent("Copy.sqlite")
        let result = try BackupFiles.save(from: api.database, to: backup)
        XCTAssertEqual(result.report.recovery?.total, 0)
        XCTAssertNil(BackupCategory.figures.portable)
        let restored = FigureService(database: try Database(url: backup))
        XCTAssertEqual(try restored.load(sample.review.id).review, sample.review)
        try api.remove(sample.review)
        XCTAssertThrowsError(try api.load(sample.review.id))
        XCTAssertEqual(try restored.load(sample.review.id).counts, sample.counts)
    }

    func testStaleEditorAndDisabledModuleCannotOverwriteAnotherWindow() throws {
        struct Preferences: Record {
            static let kind = "preferences"
            var id = UUID()
            var disabled: Set<String> = ["figures"]
        }
        let api = try store()
        let first = try printOrder
        try api.save(first, replacing: nil)
        let other = FigureService(database: try Database(url: api.database.url))
        let changed = try first.approve(.copies, enabled: true)
        try other.save(changed, replacing: first.review)
        XCTAssertThrowsError(try api.save(first, replacing: first.review))
        XCTAssertThrowsError(try api.remove(first.review))
        XCTAssertEqual(try api.load(first.review.id).review, changed.review)
        var switches = Preferences()
        try other.database.save(switches)
        XCTAssertThrowsError(try api.load(first.review.id))
        XCTAssertThrowsError(try api.remove(changed.review))
        XCTAssertThrowsError(try api.save(first, replacing: changed.review))
        switches.disabled = []
        try other.database.save(switches)
        XCTAssertEqual(try api.load(first.review.id).review, changed.review)
        try other.remove(changed.review)
        XCTAssertThrowsError(try api.save(first, replacing: changed.review))
    }

    func testReuseUnitChoicesWithoutCopyingEditorialChecks() throws {
        let value = try printOrder.approve(.copies, enabled: true)
        let checked = try value.check(value.rows[1].id)
        let copied = try checked.copy(title: "The next order")
        XCTAssertEqual(copied.review.approvals, value.review.approvals)
        XCTAssertEqual(copied.counts.checked, 0)
        XCTAssertNotEqual(copied.review.id, checked.review.id)
        XCTAssertNotEqual(copied.review.revision, checked.review.revision)
        XCTAssertEqual(try checked.copy(title: "Recovery", retainDecisions: true).counts.checked, 1)
    }

    func testReviewedWritingExcerptRequiresTheCurrentVisibleVersion() throws {
        let service = try store()
        let section = ManuscriptSection(title: "Press", body: "🖼️ 초판 2만 5천 부\n한정판 15부")
        let book = try Manuscript(draft: .init(title: "Postcards", sections: [section]))
        try service.database.save(book)
        let source = try XCTUnwrap(FigureSource(book: book, section: section, exclusions: []))
        let selection = (section.body as NSString).range(of: "한정판 15부")
        XCTAssertEqual(try service.excerpt(source, selection: selection), "한정판 15부")
        XCTAssertThrowsError(try source.preview(NSRange(location: 0, length: 1)))
        XCTAssertThrowsError(try source.preview(NSRange(location: NSNotFound, length: 8)))
        XCTAssertThrowsError(try source.preview(NSRange(location: 2, length: Int.max)))
        var policy = MemoryPolicy()
        policy.exclusions = [MemorySourceKey(kind: "manuscriptSection", id: section.id)]
        try service.database.save(policy)
        XCTAssertThrowsError(try service.excerpt(source, selection: selection))
        policy.exclusions = []
        try service.database.save(policy)
        let changed = try Manuscript(id: book.id, draft: book.draft)
        try service.database.save(changed)
        XCTAssertThrowsError(try service.excerpt(source, selection: selection))
        XCTAssertTrue(try service.database.all(FigureReview.self).isEmpty)
    }

    func testAnswerExcerptNeedsItsTaskAndRechecksPrivateTagsAndDisabledModules() throws {
        struct Preferences: Record {
            static let kind = "preferences"
            var id = UUID()
            var disabled: Set<String> = ["agents"]
        }
        let service = try store()
        var task = WorkItem(title: "Folding cards")
        var run = AgentRun(title: "Proof", agent: "Fixture", provider: .external,
                           request: .init(prompt: "Private prompt", taskID: task.id))
        run.status = .completed
        run.output = "First line\n12 sheets\nUnrelated words"
        try service.database.save(task)
        try service.database.save(run)
        let source = try XCTUnwrap(FigureSource(answer: run, task: task, exclusions: []))
        let span = (run.output as NSString).range(of: "12 sheets")
        XCTAssertEqual(try service.excerpt(source, selection: span), "12 sheets")
        var settings = Preferences()
        try service.database.save(settings)
        XCTAssertThrowsError(try service.excerpt(source, selection: span))
        settings.disabled = []
        try service.database.save(settings)
        task.tags = ["#private"]
        try service.database.save(task)
        XCTAssertThrowsError(try service.excerpt(source, selection: span))
        task.tags = []
        try service.database.save(task)
        run.output += "\nEdit outside the selection"
        try service.database.save(run)
        XCTAssertThrowsError(try service.excerpt(source, selection: span))
        run.output = "password: fake fixture"
        XCTAssertNil(FigureSource(answer: run, task: task, exclusions: []))
        try service.database.delete(WorkItem.self, id: task.id)
        XCTAssertThrowsError(try service.excerpt(source, selection: span))
    }

    func testRejectsPartialQuantitiesAndInvisibleSeparators() throws {
        for example in [
            "2 m copies", "3 million 500천 부", "1 million 5 copies", "1, 500 copies",
            "2천 3, 400 부", "5 m 20 cm", "4 kg 300 g", "3 kg each", "3부씩", "각각 3부",
            "1…3 cm", "3 cm ‑ 5 cm", "2 cm + 4 cm", "approx. 3 m", "up to 30 copies",
            "3\u{00ad}00 cm", "3\u{2063}00 cm", "3\u{061c}00 cm", "₹ 30 mm"
        ] {
            let value = try FigurePassage(example)
            XCTAssertFalse(value.items.isEmpty, example)
            XCTAssertTrue(value.items.allSatisfy { $0.caution != nil && $0.amount == nil }, example)
        }
        XCTAssertEqual(try FigurePassage("🖼️ 작가 👩🏽‍🎨 15명").items.first?.amount?.value, 15)
    }

    func testEverySpanRoundTripsAcrossGroupedValuesAndLineEndings() throws {
        var input = "", expected = [UInt64]()
        for index in 1...120 {
            let n = UInt64(index) * 99_999_997
            let prefix = index.isMultiple(of: 2) ? "🖼️ 강변 " : "초판 ".decomposedStringWithCanonicalMapping
            let ending = index.isMultiple(of: 3) ? "\r\n" : (index.isMultiple(of: 2) ? "\n" : "\u{2028}")
            input += prefix + FigureAmount.format(n) + "부를" + ending
            expected.append(n)
        }
        let parsed = try FigurePassage(input)
        XCTAssertEqual(parsed.items.count, 120)
        XCTAssertEqual(parsed.items.compactMap { $0.amount?.value }, expected)
        for (index, item) in parsed.items.enumerated() {
            let raw = try XCTUnwrap(Range(item.range, in: input))
            XCTAssertTrue(input[raw].utf8.elementsEqual(item.literal.utf8))
            XCTAssertEqual(item.line, index + 1)
            XCTAssertEqual(parsed.occurrence(at: item.range), item)
        }
    }

    func testDateAndRangeStayWholeSoTheNextFactKeepsItsCounterpart() throws {
        let value = try FigureComparison(title: "Shipping", original: "발송일 2026-12-15\n포장 3~5 kg\n너비 2 m",
                                         draft: "Date 2026/12/15\nPacking 3 to 5 kg\nWidth 200 cm")
        XCTAssertEqual(value.rows.map(\.result), [.manual, .manual, .same])
        XCTAssertEqual(value.original.items.map(\.literal), ["2026-12-15", "3~5 kg", "2 m"])
        XCTAssertEqual(value.draft.items.map(\.literal), ["2026/12/15", "3 to 5 kg", "200 cm"])
        XCTAssertEqual(try value.draft.replacing(value.draft.items[1], with: "4 kg"),
                       "Date 2026/12/15\nPacking 4 kg\nWidth 200 cm")
    }

    func testAdversarialRepetitionStaysOneToOneAtTheFigureLimit() throws {
        let side = Array(repeating: "선반 10 cm", count: FigurePassage.maxFigures).joined(separator: "\n")
        let draft = Array(repeating: "Width 100 mm", count: FigurePassage.maxFigures).joined(separator: "\n")
        let all = try FigureComparison(title: "Shelving", original: side, draft: draft)
        XCTAssertEqual(all.counts.awaitingMatchCheck, FigurePassage.maxFigures)
        XCTAssertTrue(all.rows.allSatisfy { $0.repeated && $0.alternatives.count == FigurePassage.maxFigures - 1 })
        let last = FigurePassage.maxFigures - 1
        let mapped = try all.pair(original: last, draft: 0)
        let checked = try mapped.check(.init(original: last, draft: 0))
        XCTAssertEqual(checked.counts.checked, 1)
        XCTAssertEqual(Set(checked.rows.compactMap { $0.draft?.id }).count, FigurePassage.maxFigures)
        let revised = try checked.revise(title: checked.review.title, original: side, draft: "Moved\n" + draft)
        XCTAssertEqual(revised.counts.checked, 0)
        XCTAssertThrowsError(try FigurePassage(side + "\n1 cm"))
    }
}
