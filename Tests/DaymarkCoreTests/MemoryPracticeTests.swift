import XCTest
@testable import DaymarkCore

final class MemoryPracticeTests: XCTestCase {
    func testRealPathAndWorkerOutcomesInBothLanguages() async throws {
        var options = MemoryPractice.Options()
        for language in [false, true] {
            options.korean = language
            for decision in MemoryPractice.Decision.allCases {
                options.decision = decision
                let result = try await MemoryPractice.run(options)
                XCTAssertEqual(result.path.count, 2)
                XCTAssertEqual(result.path.first?.object.id, result.path.last?.subject.id)
                XCTAssertEqual(result.path.first?.evidence.first?.quote, result.installationQuote)
                XCTAssertEqual(result.path.last?.evidence.first?.quote, result.careQuote)
                XCTAssertTrue(result.initial.facts.contains { $0.object.name == result.care })
                XCTAssertEqual(result.proposal.trust, .proposal)
                XCTAssertEqual(result.included, decision == .confirm)
                XCTAssertEqual(result.next.facts.contains(where: { $0.id == result.proposal.id && $0.trust == .confirmed }), decision == .confirm)
                XCTAssertFalse(result.next.context.contains("Private edition"))
                XCTAssertFalse(result.initial.facts.contains { $0.id == result.proposal.id })
            }
        }
    }

    func testExclusionRemovesOneLinkAndBothBriefingPassages() async throws {
        var options = MemoryPractice.Options()
        options.includeCare = false
        options.decision = .confirm
        for language in [false, true] {
            options.korean = language
            let result = try await MemoryPractice.run(options)
            XCTAssertTrue(result.path.isEmpty)
            XCTAssertFalse(result.initial.context.contains(result.care))
            XCTAssertFalse(result.next.context.contains(result.care))
            XCTAssertFalse(result.next.facts.contains { $0.object.name == result.care })
            XCTAssertTrue(result.included)
        }
    }

    func testEachRunCreatesFreshReceiptsAndSourceIdentities() async throws {
        let first = try await MemoryPractice.run(.init())
        let second = try await MemoryPractice.run(.init())
        XCTAssertNotEqual(first.initial.receipt.id, second.initial.receipt.id)
        XCTAssertNotEqual(first.initial.receipt.project, second.initial.receipt.project)
        XCTAssertNotEqual(first.path.first?.evidence.first?.source, second.path.first?.evidence.first?.source)
        XCTAssertFalse(second.included)
    }
}
