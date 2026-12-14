import Foundation

/// A comparison never pairs different locations just because their text
/// resembles one another. Repeated locations stay separate for review.
struct PassageChange: Equatable {
    typealias Passage = SnapshotFact.Passage
    enum State { case added, changed, removed, unchanged, ambiguous }
    let state: State
    let highlight: Range<String.Index>?

    static func compare(_ index: Int, side: Side, row: Change) -> PassageChange? {
        guard let earlier = row.earlier, let later = row.later, row.state == .revised else { return nil }
        let current = side == .later ? later.evidence : earlier.evidence
        let other = side == .later ? earlier.evidence : later.evidence
        guard current.indices.contains(index) else { return nil }
        let item = current[index]
        func sameLocation(_ value: Passage) -> Bool {
            value.source == item.source && value.location == item.location
        }
        let matches = other.filter(sameLocation)
        if matches.isEmpty {
            // A source outside the twelve displayed passages might have moved
            // in or out of the visible sample without changing in the workspace.
            let count = side == .later ? earlier.evidenceCount : later.evidenceCount
            guard count == other.count else { return nil }
            return .init(state: side == .later ? .added : .removed, highlight: nil)
        }
        guard matches.count == 1, current.filter(sameLocation).count == 1 else {
            return .init(state: .ambiguous, highlight: nil)
        }
        if matches[0] == item { return nil }
        let old = matches[0].quote
        let new = item.quote
        guard old != new else { return .init(state: .unchanged, highlight: nil) }
        var a = old.startIndex, b = new.startIndex
        var c = old.endIndex, d = new.endIndex
        while a < c && b < d && old[a] == new[b] {
            old.formIndex(after: &a)
            new.formIndex(after: &b)
        }
        while a < c && b < d && old[old.index(before: c)] == new[new.index(before: d)] {
            old.formIndex(before: &c)
            new.formIndex(before: &d)
        }
        return .init(state: .changed, highlight: b < d ? b..<d : nil)
    }

    var label: String {
        switch state {
        case .added: "New passage"
        case .changed: "Quote changed"
        case .removed: "Earlier passage only"
        case .unchanged: "Same quote, source updated"
        case .ambiguous: "Repeated location"
        }
    }
}
