// Reproducible in-memory fixtures. The labels describe numeric correspondence
// in supplied reading order, not general translation quality or human speed.
import DaymarkCore
import Foundation

@main
struct FigureStudy {
    private enum Outcome: String, CaseIterable {
        case control, changed, swapped, unpaired, manual, unitMismatch, needsApproval
    }

    private struct Case {
        let name: String
        let original: String
        let draft: String
        let expected: Outcome
        let approvals: [FigureUnit]

        init(_ name: String, _ original: String, _ draft: String, _ expected: Outcome, _ approvals: [FigureUnit] = []) {
            self.name = name
            self.original = original
            self.draft = draft
            self.expected = expected
            self.approvals = approvals
        }
    }

    private static let fixtures: [Case] = [
        Case("Print order", "초판 2만 5천 부", "First printing 25,000 copies", .control, [.copies]),
        Case("Reprint", "재판 3,000부를", "Reprint 3000 copies", .control, [.copies]),
        Case("Shelf", "선반 너비 80 cm", "Shelf width 800 mm", .control),
        Case("Street", "거리 2 km", "Distance 2,000 m", .control),
        Case("Paper", "용지 3천 500장", "Paper 3,500 sheets", .control, [.sheets]),
        Case("Weight", "무게 12만 g", "Weight 120 kg", .control),
        Case("Zero", "남은 수량 0개", "Remaining 0 pieces", .control, [.pieces]),
        Case("Repetition", "앞 3쪽\n뒤 3쪽", "Front 3 pages\nBack 3 pages", .control, [.pages]),
        Case("Within line", "아침 4명, 저녁 8명", "Morning 4 people, evening 8 people", .control, [.people]),
        Case("Bound", "18,446,744,073,709,551,615 mm", "18446744073709551615 mm", .control),

        Case("Missing zero", "초판 2만 5천 부", "First printing 2,500 copies", .changed, [.copies]),
        Case("Extra zero", "재판 3,000부", "Reprint 30,000 copies", .changed, [.copies]),
        Case("Digit transposition", "참석 12명", "Attendance 21 people", .changed, [.people]),
        Case("Larger unit", "선반 800 mm", "Shelf 800 cm", .changed),
        Case("Incorrect scale", "책 2만부", "Books 2 thousand copies", .changed, [.copies]),
        Case("Repeated error", "책 3부\n잡지 3부", "Books 3 copies\nMagazines 4 copies", .changed, [.copies]),
        Case("Unrounded", "18446744073709551614 mm", "18,446,744,073,709,551,615 mm", .changed),
        Case("Original missing", "본문만", "Appendix 20 pages", .unpaired),
        Case("Draft missing", "배포 300부", "Distribution", .unpaired),
        Case("Duplicate introduced", "높이 1 m", "Height 1 m\nHeight 1 m", .unpaired),
        Case("Reversed totals", "초판 40부\n재판 20부", "First 20 copies\nReprint 40 copies", .swapped, [.copies]),
        Case("Reversed measurements", "상단 2 m\n하단 30 cm", "Top 300 mm\nBottom 200 cm", .swapped),
        Case("Adjacent swap", "오전 2명, 오후 5명", "Morning 5 people, afternoon 2 people", .swapped, [.people]),
        Case("Different category", "인쇄 8장", "Print 8 copies", .unitMismatch),
        Case("Different dimension", "길이 1 m", "Length 1 kg", .unitMismatch),
        Case("Translation pending", "인쇄 8부", "Print 8 copies", .needsApproval),

        Case("Range", "3~5 mm", "3 to 5 mm", .manual),
        Case("Calendar", "2026-12-15", "2026-12-15", .manual),
        Case("Unsupported group", "2천만 부", "20,000,000 copies", .manual),
        Case("Estimated", "약 8장", "Approximately 8 sheets", .manual),
        Case("Decimal", "1.25 kg", "1,250 g", .manual),
        Case("Separator", "1,50 cm", "150 cm", .manual),
        Case("Hidden break", "3\u{200b}00 mm", "300 mm", .manual),
        Case("Lookalike", "１００ mm", "100 mm", .manual),
        Case("Overflow", "18,446,744,073,709,551,616 mm", "0 mm", .manual),
        Case("Unspecified unit", "12", "12", .manual),
        Case("Price rate", "4 kg per pack", "4 kg", .manual),
        Case("Negative", "−3 mm", "3 mm", .manual)
    ]

    private static func verify(_ fixture: Case) throws -> (flag: Bool, bagFlag: Bool?) {
        var value = try FigureComparison(title: fixture.name, original: fixture.original, draft: fixture.draft)
        for unit in fixture.approvals { value = try value.approve(unit, enabled: true) }
        let rows = value.rows
        let flag = rows.contains { $0.result != .same }
        let expected: Bool = switch fixture.expected {
        case .control: !flag
        case .changed: value.counts.different > 0 && value.counts.unmatched == 0
        case .swapped: value.counts.different == 2 && rows.allSatisfy { !$0.alternatives.isEmpty }
        case .unpaired: value.counts.unmatched == 1
        case .manual: rows.contains { $0.result == .manual } && rows.allSatisfy { $0.result == .manual || !$0.hasPair }
        case .unitMismatch: rows.map(\.result) == [.unitMismatch]
        case .needsApproval: rows.map(\.result) == [.approval(.copies)]
        }
        guard expected, value.counts.checked == 0 else {
            throw DaymarkError("Unexpected review for \(fixture.name) \(rows.map(\.result))")
        }
        let eligible = ![Outcome.manual, .needsApproval].contains(fixture.expected)
        func bag(_ passage: FigurePassage) -> [String] {
            passage.items.compactMap { $0.amount?.formatted }.sorted()
        }
        return (flag, eligible ? bag(value.original) != bag(value.draft) : nil)
    }

    private static func timeLargeReview() throws {
        let lines = (0..<FigurePassage.maxFigures).map { _ in "선반 너비 80 cm" }
        let original = lines.joined(separator: "\n")
        let draft = lines.map { _ in "Shelf width 800 mm" }.joined(separator: "\n")
        var timing = [Double]()
        for _ in 0..<7 {
            let start = ProcessInfo.processInfo.systemUptime
            let result = try FigureComparison(title: "Repeated measurements", original: original, draft: draft)
            timing.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
            guard result.rows.count == lines.count, result.rows.allSatisfy({ $0.repeated && !$0.checked }) else {
                throw DaymarkError("Unexpected repeated quantities.")
            }
        }
        print(String(format: "160 × 160 repeated figures, median of seven comparisons %.2f ms", timing.sorted()[3]))
    }

    /// These probes are outside the scored fixtures. Matching amounts
    /// alone cannot establish that a translator kept the intended meaning.
    private static func limits() throws {
        let moved = try FigureComparison(title: "Reordered paragraphs",
                                         original: "상단 2 m\n하단 30 cm", draft: "Bottom 300 mm\nTop 200 cm")
        let linked = try moved.pair(original: 0, draft: 1)
        guard moved.counts.different == 2, linked.counts.different == 0,
              linked.counts.pending == 2, linked.rows.allSatisfy({ $0.result == .same }) else {
            throw DaymarkError("The editor could not repair a change in reading order.")
        }
        let meaning = try FigureComparison(title: "Changed subject",
                                          original: "선반 너비 80 cm", draft: "Shelf height 800 mm")
        guard meaning.rows.first?.result == .same, meaning.counts.pending == 1 else {
            throw DaymarkError("Numeric equality must stay open for a meaning check.")
        }
        print("Limits reproduced. Reordered paragraphs need pairing. Equal amounts can describe different measurements.")
    }

    static func main() throws {
        var bagHits = 0, eligible = 0, changed = 0, flags = 0
        for item in fixtures {
            let result = try verify(item)
            if result.flag { flags += 1 }
            if let bagFlag = result.bagFlag {
                eligible += 1
                if bagFlag { bagHits += 1 }
                if result.flag { changed += 1 }
            }
        }
        for kind in Outcome.allCases { print(kind.rawValue, fixtures.filter { $0.expected == kind }.count) }
        print("Matched expected outcomes for all \(fixtures.count) fixtures. \(flags) need attention. Zero automatic confirmations.")
        print("Among \(eligible) comparable fixtures, reading order flags \(changed) and sorted amounts flag \(bagHits).")
        try limits()
        try timeLargeReview()
    }
}
