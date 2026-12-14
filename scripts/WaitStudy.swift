import Foundation
import DaymarkCore

@main struct MeasureWait {
    static func main() throws {
        for size in [8, 24, 47] {
            let ids = (0..<size).map { _ in UUID() }
            let list = ids.indices.map { i in
                let next = ids[(i + 1) % size]
                // A ring and four additional routes all require the next
                // proof. One supplied sample frees the whole ring.
                var options = [[next]]
                for j in 2...5 { options.append([next, ids[(i + j) % size]]) }
                return WaitItem(.init("Proof \(i)", alternatives: options), id: ids[i])
            }
            let board = try WaitBoard("Loop", items: list)
            var base = [Double](), suggestions = [Double]()
            for _ in 0..<13 {
                let start = Date()
                let status = try board.analysis()
                let after = Date()
                precondition(status.loops.first?.count == size)
                let counts = status.alternativeCounts()
                let end = Date()
                for id in ids { precondition(counts[id] == size) }
                if base.isEmpty {
                    for id in ids { precondition(status.released(byAlternativeFor: id).count == counts[id]) }
                }
                base.append(after.timeIntervalSince(start) * 1000)
                suggestions.append(end.timeIntervalSince(after) * 1000)
            }
            print(size, "items, median analysis ms", base.sorted()[6], "ms to compare all alternatives", suggestions.sorted()[6])
        }
    }
}
