import XCTest
@testable import DaymarkCore

final class TrialExchangeTests: XCTestCase {
    private let sample = #"""
    {
      "format": "daymark.trial.v1",
      "title": "점검",
      "baseline": {"name":"Old","instructions":"One"},
      "challenger": {"name":"New","instructions":"Two"},
      "checks": [{"question":"테스트?","required":true}],
      "cases": [
        {"input":"a: \"문장\"","baseline":{"input":"a: \"문장\"","text":"first","usage":{"inputTokens":0,"outputTokens":4}},
         "challenger":{"input":"a: \"문장\"","text":"second"}},
        {"input":"b","expectation":"Check b", "baseline":{"input":"b","failed":true}}
      ]
    }
    """#

    func testHarnessRoundTripWithQuotesUnicodeAndFailedReply() throws {
        let data = Data(sample.utf8)
        let plan = try TrialExchange.decode(data)
        XCTAssertEqual(plan.cases.count, 2)
        XCTAssertEqual(plan.cases[0].input, "a: \"문장\"")
        XCTAssertEqual(plan.cases[1].baseline?.source, .failed)
        XCTAssertEqual(plan.cases[1].expectation, "Check b")
        let report = TrialReport(trial: BlindTrial(plan), sources: [:])
        XCTAssertEqual(report.rows.map(\.outcome), [.ready, .failed])
        let pairs = try TrialExchange.decode(TrialExchange.encode(.pairs, report: report))
        XCTAssertEqual(pairs.cases.map(\.baseline), plan.cases.map(\.baseline))
        XCTAssertEqual(pairs.cases.map(\.challenger), plan.cases.map(\.challenger))
        XCTAssertNotEqual(pairs.cases[0].id, plan.cases[0].id)
        let template = try TrialExchange.decode(TrialExchange.encode(.template, report: report))
        XCTAssertEqual(template.cases.map(\.input), plan.cases.map(\.input))
        XCTAssertEqual(template.cases[1].expectation, "Check b")
        XCTAssertTrue(template.cases.allSatisfy { $0.baseline == nil && $0.challenger == nil })
        XCTAssertThrowsError(try TrialExchange.encode(.results, report: report))
    }

    func testStrictFilesAndBounds() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("pairs.json")
        try Data(sample.utf8).write(to: url)
        XCTAssertEqual(try TrialExchange.read(url).title, "점검")
        let link = folder.appendingPathComponent("alias.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertThrowsError(try TrialExchange.read(link))
        XCTAssertThrowsError(try TrialExchange.read(folder))
        let oversized = Data(repeating: 65, count: TrialExchange.limit + 1)
        try oversized.write(to: url)
        XCTAssertThrowsError(try TrialExchange.read(url))
        XCTAssertThrowsError(try TrialExchange.decode(oversized))
        XCTAssertThrowsError(try TrialExchange.decode(Data([0xff, 0x01])))
        for (from, to) in [
            (#""failed":true"#, #""failed":true,"text":"wrong""#),
            (#""failed":true"#, #""failed":true,"grade":"win""#),
            (#""failed":true"#, #""failed":true,"failed":true"#),
            (#""failed":true"#, #""runID":"invalid""#),
            (#""input":"b","failed""#, #""input":"other","failed""#),
            (#""outputTokens":4"#, #""outputTokens":-1"#),
            ("daymark.trial.v1", "daymark.trial.results.v1")
        ] {
            let changed = sample.replacingOccurrences(of: from, with: to)
            XCTAssertNotEqual(changed, sample)
            XCTAssertThrowsError(try TrialExchange.decode(Data(changed.utf8)))
        }
    }

    func testCapsAndDuplicateInputs() throws {
        let original = try TrialExchange.decode(Data(sample.utf8))
        var plan = original
        plan.cases.append(.init(input: "  b\n"))
        XCTAssertThrowsError(try plan.validate())
        plan = original
        plan.cases = (1...49).map { TrialCase(input: "\($0)") }
        XCTAssertThrowsError(try plan.validate())
        plan = original
        plan.cases[0].input = String(repeating: "한", count: 6000)
        XCTAssertThrowsError(try plan.validate())
        plan = original
        plan.cases[0].baseline = .supplied(String(repeating: "a", count: 64_001), input: "", candidate: plan.baseline)
        XCTAssertThrowsError(try plan.validate())
        plan = original
        plan.cases = (1...18).map { i in
            let text = String(repeating: "a", count: 64_000)
            return TrialCase(input: "\(i)", baseline: .supplied(text, input: "\(i)", candidate: original.baseline))
        }
        XCTAssertThrowsError(try plan.validate())
    }

    func testReviewExactExportAndNoOverwrite() throws {
        let plan = try TrialExchange.decode(Data(sample.utf8))
        let reviewed = try TrialExchange.review(plan)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("trial.json")
        try TrialExchange.write(reviewed, to: url)
        XCTAssertEqual(try Data(contentsOf: url), reviewed)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        XCTAssertEqual(try TrialExchange.read(url).cases.map(\.baseline), plan.cases.map(\.baseline))
        XCTAssertThrowsError(try TrialExchange.write(Data(), to: url))
        XCTAssertEqual(try Data(contentsOf: url), reviewed)
    }

    func testDocumentationPacketAndResultsAreSeparate() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("docs/examples/blind-trial.json")
        let plan = try TrialExchange.read(url)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("exercise.sqlite"))
        let service = TrialService(db)
        var trial = try service.start(service.save(plan))
        XCTAssertEqual(plan.cases.count, 6)
        let markers = ["Migrate a contact", "Open an older project", "Open an older calendar", ""]
        let yes = TrialScore([true, true]), no = TrialScore([false, false])
        for i in 0..<5 {
            let id = plan.cases[i].id
            let pair = try service.pair(trial, caseID: id)
            let grade: TrialGrade
            if i == 4 { grade = .abstain }
            else if i == 3 { grade = .scored(a: yes, b: yes) }
            else {
                grade = .scored(a: pair.a.hasPrefix(markers[i]) ? yes : no,
                                b: pair.b.hasPrefix(markers[i]) ? yes : no)
            }
            trial = try service.grade(grade, caseID: id, in: trial)
        }
        let revealed = try service.report(service.reveal(service.report(trial)))
        XCTAssertEqual(revealed.rows.map(\.outcome), [.win, .win, .loss, .tie, .abstained, .missing])
        let bytes = try TrialExchange.encode(.results, report: revealed)
        let output = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(output.contains("daymark.trial.results.v1"))
        XCTAssertFalse(output.contains(markers[0]))
        XCTAssertFalse(output.contains(trial.id.uuidString))
        XCTAssertThrowsError(try TrialExchange.decode(bytes))
    }
}
