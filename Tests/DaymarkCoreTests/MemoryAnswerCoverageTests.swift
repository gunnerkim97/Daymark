import XCTest
@testable import DaymarkCore

final class MemoryAnswerCoverageTests: XCTestCase {
    private func sources(_ passages: [String]) -> [MemoryAnswer.Source] {
        let receipt = UUID(), now = Date(timeIntervalSince1970: 1_700_000_000)
        return passages.enumerated().map { index, text in
            let key = MemorySourceKey(kind: "note", id: UUID())
            let proof = MemoryEvidence(source: key, title: "", revision: "1", location: "body", quote: text,
                                       method: .deterministic, trust: .statement, confidence: 1, recordedAt: now)
            let fact = MemoryFact(id: key.key, subject: .init(.note, "Note"), predicate: .init(rawValue: "records"),
                                  object: .init(.value, text), project: nil, category: .semantic, trust: .statement,
                                  confidence: 1, method: .deterministic, evidence: [proof], evidenceCount: 1,
                                  validFrom: nil, validUntil: nil, supersededBy: nil, negated: false, updated: now, revision: "1")
            return .init(id: index + 1, fact: fact, proof: proof, excerpt: text,
                         conflicting: false, receiptID: receipt, digest: "fixture")
        }
    }

    private func dispute(_ question: String, _ first: String, _ second: String) -> Bool {
        MemoryAnswer.CoverageCheck(question: question, sources: sources([first, second])).conflicting
    }

    func testDecisionToActDoesNotRequireTwoAccounts() {
        let inputs = sources(["We agreed to meet by the fountain."])
        for question in ["Where did we agree to meet?", "Did we agree that Lee should drive?"] {
            let check = MemoryAnswer.CoverageCheck(question: question, sources: inputs)
            let citation = MemoryAnswer.Citation(source: inputs[0], quote: inputs[0].excerpt)
            XCTAssertFalse(check.comparison)
            XCTAssertFalse(check.partial([.init(id: 1, text: "The fountain.", citations: [citation])]))
        }
        XCTAssertTrue(MemoryAnswer.CoverageCheck(question: "Do the reports agree on the venue?", sources: inputs).comparison)
        XCTAssertTrue(MemoryAnswer.CoverageCheck(question: "Do the reports agree that Lee should drive?", sources: inputs).comparison)
    }

    func testConflictingQuantitiesNeedMatchingScopeAndUnit() {
        XCTAssertTrue(dispute("How many guests?", "One report lists 19 guests.", "The other report lists 18 guests."))
        let question = "How many spools were in the Harbor delivery?"
        let first = "Harbor delivery contained 42 spools."
        XCTAssertTrue(dispute(question, first, "Harbor delivery contained 43 spools."))
        XCTAssertTrue(dispute(question, first, "Receiving log: Harbor delivery had 25 spools."))
        for other in ["Harbor delivery contained 042 spools.", "Harbor delivery contained 43 boxes.",
                      "Quarry delivery contained 43 spools.", "Draft: Harbor delivery contained 43 spools.",
                      "Harbor delivery contained 43 spools last week.", "Harbor delivery contained about 43 spools."] {
            XCTAssertFalse(dispute(question, first, other), other)
        }
        XCTAssertFalse(dispute("Can we confirm the Harbor delivery count?", "Monday Harbor delivery contained 9 spools.",
                               "Tuesday Harbor delivery contained 12 spools."))
    }

    func testKoreanQuantityWithSharedBatchAndOtherFigures() {
        let question = "겨울 연수 3차 때 수료증은 몇 장이야?"
        let first = "겨울 연수 3차. 수료증 발급 수량 125장(사본 제외)."
        let other = "행정 기록 — 겨울 연수 3차, 사본 제외 수료증 발급 수량 112장."
        XCTAssertTrue(dispute(question, first, other))
        for change in [("3차", "1차"), ("겨울", "여름"), ("장", "권"), ("제외", "포함"),
                       ("발급", "폐기"), ("행정", "이전"), ("112", "125")] {
            XCTAssertFalse(dispute(question, first, other.replacingOccurrences(of: change.0, with: change.1)), change.1)
        }
        XCTAssertFalse(dispute(question, first, "겨울 연수 3차 수료증 발급 수량 115장, 사본 8장 제외."))
    }

    func testTimeDisagreementDistinguishesOtherEventsAndDates() {
        let question = "What time is the Monday Lantern sound check?"
        let first = "Lantern on Monday. Sound check at 4:35 pm in the hall. Doors at 6."
        let other = "Monday, Lantern — final schedule. Hall, sound check at 4:45 pm. Doors at 6."
        XCTAssertTrue(dispute(question, first, other))
        for change in [("Monday", "Sunday"), ("Lantern", "Grove"), ("sound", "lighting"),
                       ("final", "original"), ("4:45 pm", "4:35 p.m."), ("4:45 pm", "16:35")] {
            XCTAssertFalse(dispute(question, first, other.replacingOccurrences(of: change.0, with: change.1)), change.1)
        }
        XCTAssertFalse(dispute("Where is the Lantern sound check?", first, other))
        XCTAssertFalse(dispute("What time is the Sunday Lantern sound check?", first, other))
        XCTAssertFalse(dispute(question, "Monday Lantern sound check at 10:20 in Room A.",
                               "Monday Lantern sound check at 10:45 in Room B."))
    }
}
