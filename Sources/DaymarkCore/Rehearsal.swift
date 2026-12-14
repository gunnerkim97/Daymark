import Foundation

/// The schedule is deliberately explicit. A rating records only the person's
/// choice and its consequences. An attempted answer never enters the record.
public struct RehearsalCard: Record {
    public static let kind = "rehearsalCard"
    public static let intervals = [1, 3, 7, 14, 30]

    public enum Rating: String, Codable, CaseIterable, Sendable {
        case again, good, easy
    }

    public struct Review: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let at: Date
        @RequiredCivilDay public private(set) var day: Date
        @RequiredCivilDay public private(set) var due: Date
        public let rating: Rating
        public let retry: Bool
        public let step: Int

        fileprivate init(at: Date, plan: Plan) {
            self.id = UUID()
            self.at = Date(timeIntervalSince1970: at.timeIntervalSince1970.rounded(.down))
            self.day = plan.day
            self.due = plan.due
            self.rating = plan.rating
            self.retry = plan.retry
            self.step = plan.step
        }
    }

    public struct Plan: Equatable, Sendable {
        public let day: Date
        public let due: Date
        public let rating: Rating
        public let retry: Bool
        public let step: Int
    }

    public let id: UUID
    public private(set) var prompt: RehearsalPrompt
    public private(set) var pending: Bool
    public private(set) var paused = false
    public let createdAt: Date
    @RequiredCivilDay public private(set) var due: Date
    public private(set) var reviews: [Review] = []
    public private(set) var revision: UUID

    private var step: Int { reviews.last?.step ?? 0 }

    init(prompt: RehearsalPrompt, pending: Bool, now: Date) {
        id = UUID()
        revision = UUID()
        self.prompt = prompt
        self.pending = pending
        createdAt = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        due = Calendar.current.startOfDay(for: now)
    }

    /// A miss resets the ladder. A same-session retry can earn tomorrow,
    /// never an interval of several days for a just-revealed answer.
    public func plan(_ rating: Rating, retry: Bool = false, now: Date = Date(), calendar: Calendar = .current) -> Plan {
        let day = calendar.startOfDay(for: now)
        let next: Int
        switch rating {
        case .again: next = 0
        case .good, .easy:
            next = retry ? 1 : min(Self.intervals.count, max(0, min(Self.intervals.count, step)) + (rating == .good ? 1 : 2))
        }
        let days = Self.intervals[max(0, next - 1)]
        return Plan(day: day, due: Planner(calendar: calendar).addingDays(days, to: day),
                    rating: rating, retry: retry, step: next)
    }

    mutating func edit(_ prompt: RehearsalPrompt, now: Date) {
        self.prompt = prompt
        if pending { due = Calendar.current.startOfDay(for: now) }
        pending = false
        revision = UUID()
    }

    mutating func setPaused(_ paused: Bool) {
        self.paused = paused
        revision = UUID()
    }

    mutating func record(_ plan: Plan, at now: Date) {
        reviews.append(Review(at: now, plan: plan))
        due = plan.due
        revision = UUID()
    }

    func validate() throws {
        try prompt.validate()
        let invalid = DaymarkError("This rehearsal card has an invalid schedule or proposal.")
        guard !pending || (prompt.supportsProposal && !paused && reviews.isEmpty),
              Set(reviews.map(\.id)).count == reviews.count else { throw invalid }
        let planner = Planner()
        var previous: Review?
        for event in reviews {
            let validRetry = previous?.rating == .again && previous?.retry == false
            guard (0...Self.intervals.count).contains(event.step),
                  !event.retry || validRetry,
                  event.due == planner.addingDays(Self.intervals[max(0, event.step - 1)], to: event.day)
            else { throw invalid }
            let expected = event.rating == .again ? 0 : event.retry ? 1 :
                min(Self.intervals.count, (previous?.step ?? 0) + (event.rating == .easy ? 2 : 1))
            guard expected == event.step else { throw invalid }
            previous = event
        }
        if let previous, due != previous.due { throw invalid }
    }
}

/// One definition of eligible work for the widget, page, search, CLI and MCP.
/// A changed source always takes precedence over any other queue.
public struct RehearsalIndex: Sendable {
    public enum Scope: String, CaseIterable, Sendable {
        case all, due, upcoming, checkSource, proposals, paused
    }

    public enum Source: String, Sendable {
        case standalone, verified, changed, missing
        public var needsCheck: Bool { self == .changed || self == .missing }
    }

    public struct Row: Identifiable, Sendable {
        public let card: RehearsalCard
        public let scope: Scope
        public let source: Source
        public var id: UUID { card.id }
    }

    public let today: Date
    public let rows: [Row]
    public let decks: [String]
    public let byID: [UUID: Row]
    private let calendar: Calendar

    public init(cards: [RehearsalCard], notes: [Note], now: Date = Date(), calendar: Calendar = .current) {
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        self.today = today
        let referenced = Set(cards.compactMap { $0.prompt.passage?.noteID })
        var sources = [UUID: (Note, String)]()
        if !referenced.isEmpty {
            for note in notes where referenced.contains(note.id) {
                sources[note.id] = (note, (try? RecallCitation.version(note)) ?? "")
            }
        }
        var entries = [Row]()
        var seen = Set<UUID>()
        for card in cards where seen.insert(card.id).inserted {
            let status: Source
            if let passage = card.prompt.passage {
                if let (note, version) = sources[passage.noteID] {
                    status = passage.matches(note, version: version) ? .verified : .changed
                } else { status = .missing }
            } else { status = .standalone }
            let scope: Scope
            if status.needsCheck { scope = .checkSource }
            else if card.pending { scope = .proposals }
            else if card.paused { scope = .paused }
            else { scope = card.due <= today ? .due : .upcoming }
            entries.append(Row(card: card, scope: scope, source: status))
        }
        rows = entries.sorted {
            if $0.card.due != $1.card.due { return $0.card.due < $1.card.due }
            if $0.card.createdAt != $1.card.createdAt { return $0.card.createdAt < $1.card.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        decks = Set(entries.map(\.card.prompt.deck)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    }

    public func cards(_ scope: Scope, deck: String? = nil, day: Date? = nil, query: String = "") -> [Row] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { row in
            let prompt = row.card.prompt
            return (scope == .all || scope == row.scope) &&
                (deck == nil || deck == prompt.deck) &&
                (day.map { calendar.isDate(row.card.due, inSameDayAs: $0) } ?? true) &&
                (term.isEmpty || prompt.front.localizedStandardContains(term) || prompt.deck.localizedStandardContains(term))
        }
    }
}
