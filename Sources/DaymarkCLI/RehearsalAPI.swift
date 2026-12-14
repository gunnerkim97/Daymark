import Foundation
import DaymarkCore

extension Command {
    static var rehearsal: [Command] {
        [
            Command("rehearsal list", "Find cards by front or deck. Due includes overdue cards. Changed and missing sources go to checkSource.", .read, [
                Field("scope", "Defaults to all.", options: RehearsalIndex.Scope.allCases.map(\.rawValue)),
                Field("deck", "Exact deck name."), .query,
                Field("limit", "Cards per page. Default 20.", .integer, bounds: 1...50),
                Field("offset", "Number of matches to skip.", .integer, bounds: 0...10_000_000)
            ]),
            Command("rehearsal log", "Read one local day of self-ratings, including retries. No answers or source passages.", .read, [
                .day, Field("deck", "Exact current deck name."),
                Field("rating", "Optional rating filter.", options: RehearsalCard.Rating.allCases.map(\.rawValue))
            ] + Field.paging),
            Command("rehearsal show", "Inspect one front. Request answer to include its saved passage, or history for self-ratings.", .read, [
                .id, Field("section", "Defaults to front.", options: ["front", "answer", "history"])
            ] + Field.paging),
            Command("rehearsal propose", "Propose a card for desktop approval. Provide a question or a unique phrase to hide. The quoted passage supplies the answer.", .write, [
                Field("anchor", "Current citation.anchor from graph recall.", required: true),
                Field("deck", "Deck name, up to 64 characters.", required: true),
                Field("question", "Question answered by the exact citation."),
                Field("blank", "Exact text to hide in the citation instead of a question.")
            ])
        ]
    }
}

extension DaymarkAPI {
    private func rehearsalSummary(_ row: RehearsalIndex.Row) -> Object {
        let card = row.card
        var values: Object = [
            "id": card.id.uuidString, "scope": row.scope.rawValue,
            "deck": card.prompt.deck, "front": card.prompt.front, "hasBlank": card.prompt.blank != nil,
            "source": row.source.rawValue, "pendingApproval": card.pending, "paused": card.paused
        ]
        if !card.pending { values["due"] = AgentUsageReport.dayKey(card.due, calendar: Calendar(identifier: .gregorian)) }
        return values
    }

    private func proposeCard(_ input: Parameters) throws -> RehearsalCard {
        guard input.has("question") != input.has("blank") else {
            throw DaymarkError("Supply either a question or one exact phrase to hide.")
        }
        let citation = try RecallInspection(anchor: input.string("anchor"), in: db, context: 0).citation
        let source = try RehearsalPassage(citation, in: fetch(Note.self, citation.noteID))
        let deck = input.string("deck")
        let prompt: RehearsalPrompt
        if input.has("question") {
            prompt = try RehearsalPrompt(deck: deck, question: input.string("question"), answer: source.quote, passage: source)
        } else {
            let blank = input.string("blank")
            guard !blank.isEmpty, let first = source.quote.range(of: blank, options: .literal),
                  first == source.quote.range(of: blank, options: [.literal, .backwards]) else {
                throw DaymarkError("Choose a phrase that appears exactly once in the citation.")
            }
            prompt = try RehearsalPrompt(deck: deck, passage: source, blank: NSRange(first, in: source.quote))
        }
        return try RehearsalService(database: db).propose(prompt)
    }

    func rehearsal(_ command: String, _ input: Parameters) throws -> Object {
        if command == "rehearsal log" {
            let day = try input.day()
            let records = try db.all(RehearsalCard.self)
            let log = RehearsalLog(cards: records, ending: day, deck: input.has("deck") ? input.string("deck") : nil)
            let rating = RehearsalCard.Rating(rawValue: input.string("rating"))
            let items = log.days.last?.ratings(rating) ?? []
            var output = try input.page(items) { item in
                var data = try Wire.object(item.review)
                data["cardID"] = item.card.id.uuidString
                data["front"] = item.card.prompt.front
                data["deck"] = item.card.prompt.deck
                return data
            }
            output["day"] = AgentUsageReport.dayKey(day, calendar: Calendar(identifier: .gregorian))
            return output
        }
        let (cards, notes) = try db.transaction { () -> ([RehearsalCard], [Note]) in
            let cards: [RehearsalCard]
            switch command {
            case "rehearsal list": cards = try db.all(RehearsalCard.self)
            case "rehearsal show": cards = [try fetch(RehearsalCard.self, input.id())]
            case "rehearsal propose": cards = [try proposeCard(input)]
            default: throw DaymarkError("Choose a Rehearsal command.")
            }
            let ids = Set(cards.compactMap { $0.prompt.passage?.noteID })
            return (cards, try ids.compactMap { try db.get(Note.self, id: $0) })
        }
        let index = RehearsalIndex(cards: cards, notes: notes)
        if command == "rehearsal list" {
            let scope = RehearsalIndex.Scope(rawValue: input.string("scope")) ?? .all
            let filtered = index.cards(scope, deck: input.has("deck") ? input.string("deck") : nil, query: input.string("query"))
            let page = Parameters(values: input.values.merging(["limit": 20]) { supplied, _ in supplied })
            return page.page(filtered, transform: rehearsalSummary)
        }
        guard let row = index.rows.first else { throw DaymarkError("No matching card.") }
        var result = rehearsalSummary(row)
        switch input.string("section", "front") {
        case "answer":
            result["answer"] = row.card.prompt.answer
            if let source = row.card.prompt.passage { result["passage"] = try Wire.object(source) }
            if let range = row.card.prompt.blank { result["blank"] = try Wire.object(range) }
        case "history":
            let page = try input.page(Array(row.card.reviews.reversed())) { try Wire.object($0) }
            result.merge(page) { _, new in new }
        default: break
        }
        return result
    }
}
