import Foundation

/// A rating keeps the civil day on which it was made, even if a later
/// time-zone change moves its timestamp across local midnight.
public struct RehearsalLog: Sendable {
    public struct Entry: Identifiable, Sendable {
        public var id: String { card.id.uuidString + review.id.uuidString }
        public let card: RehearsalCard
        public let review: RehearsalCard.Review
    }

    public struct Day: Identifiable, Sendable {
        public var id: Date { date }
        public let date: Date
        public let entries: [Entry]

        public func ratings(_ rating: RehearsalCard.Rating?) -> [Entry] {
            guard let rating else { return entries }
            return entries.filter { $0.review.rating == rating }
        }
    }

    public let days: [Day]

    public init(cards: [RehearsalCard], ending: Date, deck: String? = nil, calendar: Calendar = .current) {
        let planner = Planner(calendar: calendar)
        let start = planner.addingDays(-6, to: ending)
        let stop = calendar.startOfDay(for: ending)
        var entries = [Date: [Entry]]()
        for card in cards where deck == nil || card.prompt.deck == deck {
            for record in card.reviews where record.day >= start && record.day <= stop {
                entries[record.day, default: []].append(.init(card: card, review: record))
            }
        }
        days = (0...6).map { offset in
            let date = planner.addingDays(offset, to: start)
            let items = entries[date, default: []].sorted {
                if $0.review.at != $1.review.at { return $0.review.at > $1.review.at }
                return $0.id < $1.id
            }
            return Day(date: date, entries: items)
        }
    }
}
