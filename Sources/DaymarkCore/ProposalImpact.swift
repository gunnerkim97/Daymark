import Foundation

/// Count each open task's full estimate once on its planned civil day.
/// This is planned effort, independent of placement on the clock.
public struct ProposalDayImpact: Identifiable, Equatable, Sendable {
    public let id: Date
    public let before: Int
    public let after: Int
    public let keys: [String]
    public var minutesAdded: Int { after - before }

    static func days(for rows: [ChangeProposal.Row]) -> Set<Date> {
        var result = Set<Date>()
        for row in rows {
            guard let after = row.after, row.before?.day != after.day || row.before?.duration != after.duration else { continue }
            if let day = row.before?.day { result.insert(day) }
            if let day = after.day { result.insert(day) }
        }
        return result
    }
}

extension ProposalReview {
    /// Selection changes use the same immutable baseline as conflict
    /// checks. Applying the proposal recomputes the affected days.
    public func impact(for selected: Set<String>) -> [ProposalDayImpact] {
        let rows = proposal.rows.filter { selected.contains($0.key) }
        return ProposalDayImpact.days(for: rows).sorted().compactMap { day in
            let before = plannedMinutes[day, default: 0]
            var after = before
            var keys = [String]()
            for row in rows {
                let old = row.before?.day == day ? row.before?.duration ?? 0 : 0
                let new = row.after?.day == day ? row.after?.duration ?? 0 : 0
                if old != new {
                    after += new - old
                    keys.append(row.key)
                }
            }
            guard !keys.isEmpty, after >= 0 else { return nil }
            return ProposalDayImpact(id: day, before: before, after: after, keys: keys)
        }
    }
}
