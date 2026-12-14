import Foundation

public struct RehearsalService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Change: Sendable {
        public let before: RehearsalCard?
        public let after: RehearsalCard?
        fileprivate init(before: RehearsalCard?, after: RehearsalCard?) {
            self.before = before
            self.after = after
        }
    }

    private func check(_ card: RehearsalCard) throws {
        guard let saved = try database.get(RehearsalCard.self, id: card.id),
              saved.revision == card.revision,
              try Database.encoder().encode(saved) == Database.encoder().encode(card) else {
            throw DaymarkError("This card changed elsewhere. Reopen it before making another change.")
        }
    }

    private func verify(_ prompt: RehearsalPrompt) throws {
        guard let passage = prompt.passage else { return }
        guard let note = try database.get(Note.self, id: passage.noteID), passage.matches(note) else {
            throw DaymarkError("This source changed or was removed. Check the passage before studying.")
        }
    }

    /// Only the desktop approval flow calls this for an existing proposal.
    @discardableResult
    public func save(_ prompt: RehearsalPrompt, replacing original: RehearsalCard? = nil,
                     now: Date = Date()) throws -> Change {
        try prompt.validate()
        return try database.transaction {
            try verify(prompt)
            var card: RehearsalCard
            if let original {
                try check(original)
                guard !original.pending || prompt.passage != nil else {
                    throw DaymarkError("Confirm a source passage before accepting a proposal.")
                }
                card = original
                card.edit(prompt, now: now)
            } else {
                card = RehearsalCard(prompt: prompt, pending: false, now: now)
            }
            try database.save(card)
            return Change(before: original, after: card)
        }
    }

    /// Tool-created proposals must quote an exact answer, or hide text from
    /// the verified passage. They can never enter the study queue on their own.
    @discardableResult
    public func propose(_ prompt: RehearsalPrompt, now: Date = Date()) throws -> RehearsalCard {
        try prompt.validate()
        guard prompt.supportsProposal else { throw DaymarkError("A proposal must use the exact source passage as its answer.") }
        return try database.transaction {
            try verify(prompt)
            if let existing = try database.all(RehearsalCard.self).first(where: { $0.prompt == prompt }) {
                return existing
            }
            let card = RehearsalCard(prompt: prompt, pending: true, now: now)
            try database.save(card)
            return card
        }
    }

    @discardableResult
    public func setPaused(_ paused: Bool, for original: RehearsalCard) throws -> Change {
        try database.transaction {
            try check(original)
            guard !original.pending else { throw DaymarkError("Review this proposal first.") }
            var card = original
            card.setPaused(paused)
            try database.save(card)
            return Change(before: original, after: card)
        }
    }

    @discardableResult
    public func remove(_ card: RehearsalCard) throws -> Change {
        try database.transaction {
            try check(card)
            try database.delete(RehearsalCard.self, id: card.id)
            return Change(before: card, after: nil)
        }
    }

    fileprivate func record(_ original: RehearsalCard, plan: RehearsalCard.Plan, now: Date) throws -> Change {
        try database.transaction {
            try check(original)
            try verify(original.prompt)
            guard !original.paused, !original.pending,
                  plan == original.plan(plan.rating, retry: plan.retry, now: now),
                  plan.retry || original.due <= plan.day else {
                throw DaymarkError("The schedule changed. Check the new review dates before rating.")
            }
            var card = original
            card.record(plan, at: now)
            try database.save(card)
            return Change(before: original, after: card)
        }
    }

    public func undo(_ change: Change) throws {
        try database.transaction {
            if let after = change.after { try check(after) }
            else if let before = change.before, try database.get(RehearsalCard.self, id: before.id) != nil {
                throw DaymarkError("This card was already restored.")
            }
            if let before = change.before { try database.save(before) }
            else if let after = change.after { try database.delete(RehearsalCard.self, id: after.id) }
        }
    }
}

/// Freeze the roster when a person starts, even across midnight. Queue edits
/// happen only after their corresponding database write succeeds.
public struct RehearsalSession: Sendable {
    public struct Turn: Sendable, Identifiable {
        public let card: RehearsalCard
        public let retry: Bool
        public var id: UUID { card.revision }
    }

    private struct Step: Sendable {
        let turn: Turn
        let change: RehearsalService.Change
        let insertedRetry: Bool
    }

    private var pending: [Turn]
    private var steps = [Step]()
    public private(set) var skipped = 0
    public var current: Turn? { pending.first }
    public var remaining: Int { pending.count }
    public var ratings: Int { steps.count }
    public var reviewed: Int { steps.filter { !$0.turn.retry }.count }
    public var canUndo: Bool { !steps.isEmpty }
    public var canRetry: Bool { current?.retry == false && pending.count >= 3 }
    public var missed: [RehearsalCard] {
        steps.compactMap { step in
            guard !step.turn.retry, let result = step.change.after, result.reviews.last?.rating == .again else { return nil }
            return result
        }
    }

    public init(_ rows: [RehearsalIndex.Row], limit: Int = 5) {
        var seen = Set<UUID>()
        pending = rows.filter { $0.scope == .due && seen.insert($0.id).inserted }
            .prefix(min(50, max(1, limit))).map { Turn(card: $0.card, retry: false) }
    }

    public mutating func skip() {
        if !pending.isEmpty {
            pending.removeFirst()
            skipped += 1
        }
    }

    public mutating func rate(_ plan: RehearsalCard.Plan, turn: Turn, using service: RehearsalService,
                              now: Date = Date()) throws {
        guard let current, current.id == turn.id, current.card.id == turn.card.id,
              current.retry == plan.retry else { throw DaymarkError("Review the current card before rating.") }
        let change = try service.record(current.card, plan: plan, now: now)
        let retry = plan.rating == .again && canRetry
        pending.removeFirst()
        if retry, let result = change.after { pending.insert(Turn(card: result, retry: true), at: 2) }
        steps.append(Step(turn: current, change: change, insertedRetry: retry))
    }

    public mutating func undo(using service: RehearsalService) throws {
        guard let step = steps.last else { return }
        try service.undo(step.change)
        steps.removeLast()
        if step.insertedRetry { pending.removeAll { $0.retry && $0.card.id == step.turn.card.id } }
        pending.insert(step.turn, at: 0)
    }
}
