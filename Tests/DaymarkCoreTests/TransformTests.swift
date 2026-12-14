import XCTest
@testable import DaymarkCore

final class TransformTests: XCTestCase {
    private let rows = "Ticket,Name,Pickup\n007,Hana,007\n014,민서,028\n000,🧑🏽‍🎨,901\n222,Lin,\n"
    private let pickup = TransformPattern([.init("Name"), .init("Pickup", before: " / ")])
    private func table(_ text: String) throws -> TableSource { try TableSource(data: Data(text.utf8)) }

    private func folder() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return path
    }

    func testAmbiguousRuleAsksOnARealRecordAndKeepsLeadingZeros() throws {
        let source = try table(rows)
        let guesses = try TransformInference(source: source, record: 2, example: "Hana / 007")
        XCTAssertNil(guesses.resolved)
        XCTAssertEqual(guesses.patterns.count, 2)
        XCTAssertEqual(guesses.question?.record, 3)
        let choices = try XCTUnwrap(guesses.question?.choices)
        XCTAssertEqual(choices.map(\.text), ["민서 / 014", "민서 / 028"])
        let answer = try TransformInference(source: source, patterns: choices[1].patterns)
        XCTAssertEqual(answer.resolved, pickup)
        let report = try TransformResult(source: source, pattern: pickup)
        XCTAssertEqual(report.rows[2].value, "🧑🏽‍🎨 / 901")
        XCTAssertEqual(report.rows[3].missing, ["Pickup"])
        XCTAssertEqual(report.rows[3].caution, .missing)
        XCTAssertThrowsError(try report.encode(.clipboard))
        let fixed = try TransformResult(source: source, pattern: pickup, corrections: [5: "Lin / Staff"])
        XCTAssertEqual(fixed.corrections, 1)
        XCTAssertEqual(fixed.rows[3].value, "Lin / Staff")
        XCTAssertEqual(fixed.warnings, 0)
        XCTAssertEqual(report.rows[3].value, nil)
        XCTAssertEqual(String(decoding: try fixed.encode(.clipboard), as: UTF8.self), "Hana / 007\n민서 / 028\n🧑🏽‍🎨 / 901\nLin / Staff")
    }

    func testBestSplitWinsAndEquivalentColumnsRequireChoice() throws {
        let source = try table("A,B,C,D\nx,x,x,x\nL,L,L,R\nL,L,R,R\nL,L,,R")
        let result = try TransformInference(source: source, record: 2, example: "x")
        XCTAssertEqual(result.question?.record, 4)
        let subset = try XCTUnwrap(result.question?.choices.first?.patterns)
        let followUp = try TransformInference(source: source, patterns: subset)
        XCTAssertNil(followUp.question)
        XCTAssertEqual(followUp.patterns.map { $0.fields[0].column }, ["A", "B"])
        XCTAssertNil(followUp.resolved)
    }

    func testInferenceSupportsSelectorsAndNamesBeyondLatin() throws {
        let source = try table("Name,Email\nHana Lee,hana@new.example\n민서 최,min@local.example\nLu Chen,unknown")
        let picked = try TransformInference(source: source, record: 2, example: "[HL] new.example")
        let rule = try XCTUnwrap(picked.resolved)
        XCTAssertEqual(rule.fields.map(\.part), [.initials, .domain])
        let report = try TransformResult(source: source, pattern: rule)
        XCTAssertEqual(report.rows[1].value, "[민최] local.example")
        XCTAssertEqual(report.rows[2].missing, ["Email"])
        let names = try TransformInference(source: source, record: 2, example: "Lee, Hana")
        let inverted = try XCTUnwrap(names.resolved)
        XCTAssertEqual(try TransformResult(source: source, pattern: inverted).rows[1].value, "최, 민서")
        let uppercase = try TransformInference(source: source, record: 2, example: "HANA LEE!")
        XCTAssertEqual(uppercase.resolved?.fields.first?.part, .uppercase)
        XCTAssertEqual(uppercase.resolved?.suffix, "!")
        let multi = try table("Name\n🧑🏽‍🎨 Han\nAda Lovelace")
        let initials = try XCTUnwrap(TransformInference(source: multi, record: 2, example: "🧑🏽‍🎨H").resolved)
        XCTAssertEqual(try TransformResult(source: multi, pattern: initials).rows[1].value, "AL")
    }

    func testInferenceRejectsLiteralsOverflowsAndInvalidRows() throws {
        let source = try table(rows)
        for bad in ["Hana at 007", "Hana00722", "Hana🧑🏽‍🎨", "Hana\n007", "", String(repeating: "x", count: 321)] {
            XCTAssertThrowsError(try TransformInference(source: source, record: 2, example: bad))
        }
        XCTAssertThrowsError(try TransformInference(source: source, record: 1, example: "Hana"))
        XCTAssertThrowsError(try TransformInference(source: source, record: Int.min, example: "Hana"))
        XCTAssertThrowsError(try TransformInference(source: source, record: 6, example: "Hana"))
        XCTAssertThrowsError(try TransformResult(source: source, pattern: TransformPattern([])))
        XCTAssertThrowsError(try TransformResult(source: source, pattern: pickup, corrections: [1: "change"]))
        XCTAssertThrowsError(try TransformResult(source: source, pattern: pickup, corrections: [2: " "]))
        XCTAssertThrowsError(try TransformPattern([.init("Name", before: "secret")]).validate())
        XCTAssertThrowsError(try TransformPattern([.init("Name")], suffix: String(repeating: "-", count: 13)).validate())
        let repeated = try table("A,B,C,D,E,F,G,H,I\n1,1,1,1,1,1,1,1,1")
        XCTAssertThrowsError(try TransformInference(source: repeated, record: 2, example: "11"))
    }

    func testFormulaAndMultilineRowsUseJSONWithoutSilentRewriting() throws {
        let source = try table("Name,Pickup\n\"first\nlast\",0007\n\" =3\",0008\n\"blue, \"\"box\"\"\",0099")
        let result = try TransformResult(source: source, pattern: pickup)
        XCTAssertEqual(result.rows.map(\.record), [2, 3, 4])
        XCTAssertEqual(result.rows[0].caution, .split)
        XCTAssertEqual(result.rows[1].caution, .formula)
        XCTAssertEqual(result.rows[2].caution, nil)
        XCTAssertThrowsError(try result.encode(.csv))
        XCTAssertThrowsError(try result.encode(.clipboard))
        let exported = try JSONSerialization.jsonObject(with: result.encode(.json)) as? [[String: Any]]
        XCTAssertEqual(exported?.first?["value"] as? String, "first\nlast / 0007")
        XCTAssertEqual(exported?[1]["caution"] as? String, "formula")
        let fixed = try TransformResult(source: source, pattern: pickup, corrections: [2: "A", 3: "B"])
        let parsed = try TableSource(data: fixed.encode(.csv))
        XCTAssertEqual(parsed.rows, [["A"], ["B"], ["blue, \"box\" / 0099"]])
        for unsafe in ["=1", "+1", "-1", "@x", "  @name", "＋1", "＠x", "＝1", "－1", "\u{FEFF}=2", "'+3", "\"-1"] {
            XCTAssertEqual(TransformResult.caution(unsafe), .formula)
        }
        for unsafe in ["a\tb", "\rc", "a\u{2028}b", "x\r\ny", "\u{0000}"] {
            XCTAssertEqual(TransformResult.caution(unsafe), .split)
        }
        XCTAssertNil(TransformResult.caution("🧑🏽‍🎨 / 901"))
    }

    func testReorderedRenamedHeadingsAndDuplicates() throws {
        let reordered = try table("Pickup,Name\n007,Hana\n007,Hana\n007,Lin\n008,Hana")
        let report = try TransformResult(source: reordered, pattern: pickup)
        XCTAssertEqual(report.duplicates, 2)
        XCTAssertEqual(report.rows.map(\.duplicate), [true, true, false, false])
        XCTAssertEqual(report.rows[0].value, "Hana / 007")
        XCTAssertEqual(try TransformResult(source: reordered, pattern: pickup, corrections: [3: "Exception"]).duplicates, 0)
        XCTAssertThrowsError(try TransformResult(source: table("Name,Ticket\nHana,017"), pattern: pickup))
        XCTAssertThrowsError(try table("Name,name\nHana,Lin"))
    }

    func testEquivalentColumnsKeepAllSixtyFourChoicesWithRepeatedInitials() throws {
        let header = (1...64).map { "C\($0)" }.joined(separator: ",")
        let label = String(repeating: "A", count: 18)
        let row = Array(repeating: label, count: 64).joined(separator: ",")
        let source = try table(header + "\n" + row)
        let result = try TransformInference(source: source, record: 2, example: label)
        XCTAssertEqual(result.patterns.count, 64)
        XCTAssertNil(result.question)
        XCTAssertEqual(result.patterns.last?.fields.first?.column, "C64")
    }

    func testJoinedCharactersInHeadersAndRuleNames() throws {
        let source = try table("🧑🏽‍🎨 Artist\nAda Lovelace\n민서 최")
        let pattern = try XCTUnwrap(TransformInference(source: source, record: 2, example: "AL").resolved)
        XCTAssertEqual(try TransformResult(source: source, pattern: pattern).rows.last?.value, "민최")
        try TransformRule(name: "Artist 🧑🏽‍🎨", pattern: pattern).validate()
        XCTAssertThrowsError(try TransformRule(name: "Hidden\u{202E}text", pattern: pattern).validate())
        XCTAssertThrowsError(try TransformPattern([.init("Column\tname")]).validate())
    }

    func testQuestionsRemainDeterministicAfterHundredsOfMatchingRows() throws {
        let source = try table("A,B\n" + String(repeating: "001,001\n", count: 9999) + "000,123")
        let report = try TransformInference(source: source, record: 2, example: "001")
        XCTAssertEqual(report.question?.record, 10001)
        XCTAssertEqual(report.question?.choices.map(\.text), ["000", "123"])
    }

    func testTransformServiceGuardsStaleRenamesDuplicatesAndDeletes() throws {
        let file = try folder().appendingPathComponent("rules.sqlite")
        let db = try Database(url: file)
        let store = TransformService(database: db)
        let row = TransformRule(name: "Pickup", pattern: pickup)
        try store.replace(nil, with: row)
        XCTAssertThrowsError(try store.replace(nil, with: TransformRule(name: "PICKUP", pattern: pickup)))
        var change = row
        change.name = "Print labels"
        try TransformService(database: Database(url: file)).replace(row, with: change)
        XCTAssertThrowsError(try store.replace(row, with: nil))
        XCTAssertEqual(try db.get(TransformRule.self, id: row.id), change)
        XCTAssertThrowsError(try store.replace(change, with: TransformRule(name: "Other", pattern: pickup)))
        try store.replace(change, with: nil)
        XCTAssertTrue(try db.all(TransformRule.self).isEmpty)
    }

    func testTransformedTaskTitlesStayLiteralAndUndoOnlyUntouchedResults() throws {
        let path = try folder().appendingPathComponent("titles.sqlite")
        let db = try Database(url: path)
        let service = BatchCapture(database: db)
        let project = Project(name: "Print day")
        try db.save(project)
        let title = "- [x] Process tomorrow +Orders #studio 45m !!"
        let values = [2: title, 15: "Other", 10: title]
        let plan = try service.previewTitles(values, projectID: project.id)
        XCTAssertEqual(plan.rows.map(\.line), [2, 10, 15])
        XCTAssertEqual(plan.rows.map(\.selected), [true, false, true])
        XCTAssertTrue(plan.rows.allSatisfy { !$0.parsed && !$0.checked && $0.day == nil && $0.tags.isEmpty && $0.steps.isEmpty })
        XCTAssertEqual(plan.rows[0].title, title)
        let result = try service.apply(plan)
        XCTAssertEqual(result.tasks.map(\.title), [title, "Other"])
        XCTAssertTrue(result.tasks.allSatisfy { $0.projectID == project.id })
        XCTAssertThrowsError(try service.apply(plan))
        try Triage(database: db).undo(result)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        let corrected = try service.apply(plan)
        var edited = corrected.tasks[0]
        edited.title = "New title"
        try db.storeTask(edited)
        XCTAssertThrowsError(try Triage(database: db).undo(corrected))
        XCTAssertEqual(try db.all(WorkItem.self).count, 2)
    }

    func testTransformTaskPreviewLimitsAndStaleDuplicates() throws {
        let path = try folder().appendingPathComponent("titles.sqlite")
        let db = try Database(url: path)
        let service = BatchCapture(database: db)
        for invalid: [Int:String] in [[:], [0: "bad record"], [1: "a\nb"], [1: ""], [2: String(repeating: "x", count: 8193)]] {
            XCTAssertThrowsError(try service.previewTitles(invalid))
        }
        XCTAssertThrowsError(try service.previewTitles(Dictionary(uniqueKeysWithValues: (1...201).map { ($0, "Title") })))
        let plan = try service.previewTitles([2: "Review proof", 8: "Call press"])
        try Database(url: path).storeTask(WorkItem(title: "Review proof"))
        XCTAssertThrowsError(try service.apply(plan))
        let fresh = try service.refresh(plan)
        XCTAssertEqual(fresh.preservingSelection([2,8], from: plan), [8])
        XCTAssertEqual(try db.all(WorkItem.self).count, 1)
    }

    func testTransformSharingCannotTravelThroughAnImport() throws {
        let home = try folder()
        let db = try Database(url: home.appendingPathComponent("local.sqlite"))
        var row = TransformRule(name: "Pickup", pattern: pickup)
        row.shared = true
        try db.save(row)
        let snapshot = try ArchiveIO.workspace(in: db)
        XCTAssertEqual(snapshot.counts[.transforms], 1)
        let hidden = try snapshot.data(sections: [.tasks])
        let visible = try snapshot.data(sections: [.transforms])
        let decoded = try Database.decoder().decode(ArchiveContent.self, from: visible)
        XCTAssertEqual(decoded.transforms, [row.privateCopy])
        XCTAssertEqual(try ArchiveIO.preview(visible, format: .json, in: db).additions, 0)
        var malicious = decoded
        malicious.transforms[0].shared = true
        let forged = try Database.encoder().encode(malicious)
        let backup = home.appendingPathComponent("backup.sqlite")
        try db.backup(to: backup)
        for (format, bytes) in [(ArchiveFormat.json, forged), (.sqlite, try Data(contentsOf: backup))] {
            let target = try Database(url: home.appendingPathComponent(UUID().uuidString))
            XCTAssertEqual(try ArchiveIO.preview(hidden, format: .json, in: target).additions, 0)
            let imported = try ArchiveIO.preview(bytes, format: format, in: target)
            XCTAssertEqual(imported.additions, 1)
            try imported.merge(sections: [.transforms])
            XCTAssertEqual(try target.all(TransformRule.self), [row.privateCopy])
        }
        malicious.transforms[0].name = ""
        XCTAssertThrowsError(try ArchiveIO.preview(Database.encoder().encode(malicious), format: .json, in: db))
        XCTAssertTrue(try db.all(TransformRule.self).first?.shared == true)
    }
}
