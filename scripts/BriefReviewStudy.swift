// Deterministic change study. No workspace, agents, files or network calls.
// Simulate the exact same manual range selections before comparing revisions.
import DaymarkCore
import Foundation

@main
struct BriefReviewStudy {
    private static func measure<T>(_ action: () throws -> T) rethrows -> (T, Double) {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try action()
        return (result, (ProcessInfo.processInfo.systemUptime - start) * 1000)
    }

    private static func reading(_ review: BriefReview) throws -> BriefReading {
        guard let result = BriefPolicy().resolve(review) else { throw DaymarkError("Could not read synthetic brief.") }
        return result
    }

    private static func fixture(_ size: Int) throws -> (BriefReading, String, Set<UUID>, [String]) {
        var old = [String](), revised = [String](), quotes = [String]()
        var selected = [NSRange](), requirements = [BriefRequirement](), truth = Set<UUID>()
        var position = 0
        for index in 0..<size {
            let key = String(format: "%04d", index + 1)
            let requirement = BriefRequirement(text: "Caption and print reference", deliverable: "Plate " + key)
            let quote = index.isMultiple(of: 2) ? "강의 기억 \(key) — 여름 아침" : "Morning at the river \(key) 🌅"
            let context = String(repeating: " Wall proof for the east gallery.", count: 11)
            let line = "Approved  " + quote + context
            old.append(line)
            selected.append(NSRange(location: position + 10, length: quote.utf16.count))
            quotes.append(quote)
            position += line.utf16.count + 1
            requirements.append(requirement)
            switch index % 6 {
            case 1:
                revised.append("Approved  " + quote.replacingOccurrences(of: key, with: "replacement") + context)
            case 2:
                revised.append("Rejected  " + quote + context)
            case 3:
                revised.append(line)
                revised.append("Second position  " + quote)
            case 4: break
            default:
                revised.append(line)
                truth.insert(requirement.id)
            }
        }
        let first = try BriefReview(title: "Galleries", draft: .written(old.joined(separator: "\n")), requirements: requirements)
        var active = try reading(first)
        for (item, range) in zip(requirements, selected) {
            active = try reading(active.applying(.link(item.id, range: range)))
            active = try reading(active.applying(.check(item.id, note: "")))
        }
        guard active.counts.checked == size else { throw DaymarkError("Missing initial checks.") }
        return (active, revised.reversed().joined(separator: "\n"), truth, quotes)
    }

    private static func compare(_ size: Int) throws {
        let (active, replacement, truth, quotes) = try fixture(size)
        let naive = Set(zip(active.rows, quotes).compactMap { row, text -> UUID? in
            replacement.range(of: text, options: .literal) != nil ? row.id : nil
        })
        var timings = [Double](), kept = Set<UUID>()
        for _ in 0..<9 {
            let (result, ms) = try measure {
                try reading(active.applying(.draft(.written(replacement))))
            }
            kept = Set(result.filtered(.linked).map(\.id))
            guard kept == truth, result.counts.checked == 0 else { throw DaymarkError("Revision mismatch.") }
            timings.append(ms)
        }
        print("Requirements \(size)  draft UTF16 \(active.text?.utf16.count ?? 0)  expected safe moves \(truth.count)")
        print("  Literal presence kept \(naive.count), incorrect \(naive.subtracting(truth).count)")
        print("  Unique and unchanged kept \(kept.count), incorrect \(kept.subtracting(truth).count), reopened \(size)")
        print(String(format: "  Revision median %.2f ms across 9 passes", timings.sorted()[4]))
    }

    private static func language() throws {
        let commitments = [
            "We will deliver by Friday.", "We'll send the proofs.", "I promise a new caption.",
            "I shall deliver tomorrow.", "금요일까지 제출합니다.", "사진을 보내겠습니다.",
            "자료를 보낼 예정입니다.", "We intend to pay the invoice.", "You have my word.",
            "제출할게요.", "We guarantee a refund.", "Our next print date is assured."
        ]
        let neutral = [
            "A portrait of Will.", "I will not confirm a deadline.", "An old printed label.",
            "We read the proof.", "The gallery is closed.", "이미 보냈습니다.", "일정 미정.",
            "No guarantee was offered.", "The caption is missing.", "사진 자료.", "복사본입니다.", "Proof reference."
        ]
        let body = (commitments + neutral).joined(separator: "\n")
        let brief = try BriefReview(title: "Promised work", draft: .written(body), requirements: BriefReview.expand("One print"))
        let uncovered = try reading(brief).uncovered()
        let flagged = Set(uncovered.filter { $0.hints.contains(.promise) }.map(\.text))
        guard uncovered.count == commitments.count + neutral.count else { throw DaymarkError("Missing review segments.") }
        print("Visible excerpts \(uncovered.count). Possible-promise cue found \(flagged.intersection(commitments).count)/\(commitments.count) commitments and flagged \(flagged.intersection(neutral).count)/\(neutral.count) neutral examples.")
    }

    static func main() throws {
        for size in [6, 24, 120, 240] { try compare(size) }
        try language()
    }
}
