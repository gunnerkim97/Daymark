import Foundation
import DaymarkCore

extension Command {
    static var canvases: [Command] {
        let version = Field("ifVersion", "Canvas version from the latest list, show or write.", required: true)
        let board: [Field] = [.id, version]
        let card = Field("card", "Canvas card UUID, separate from its source record.", required: true)
        let ink = Field("ink", "Sticky note color.", options: CanvasBoard.Ink.allCases.map(\.rawValue))
        func point(required: Bool) -> [Field] {
            let range = -CanvasBoard.limit...CanvasBoard.limit
            return [Field("x", "Card center in points, increasing rightward.", .integer, required: required, bounds: range),
                    Field("y", "Card center in points, increasing downward.", .integer, required: required, bounds: range)]
        }
        return [
            Command("canvas list", "Named spatial boards with card and arrow counts.", .read, [.query] + Field.paging),
            Command("canvas show", "Current cards, arrows and live source titles. Sticky notes include their text.", .read, [.id]),
            Command("canvas add", "Create an empty named board.", .write, [.title]),
            Command("canvas place", "Place a sticky note or an existing item. Omit both coordinates to find free space.", .write,
                    board + [Field("kind", "Card type.", required: true,
                                   options: ["sticky"] + CanvasBoard.available.map(\.rawValue)),
                             Field("record", "Required source UUID for a linked card."),
                             Field("text", "Required only for a sticky note. Up to 640 characters."), ink] + point(required: false)),
            Command("canvas move", "Place a card at an exact point. Leaves its source unchanged.", .write,
                    board + [card] + point(required: true)),
            Command("canvas edit", "Rename the board or edit a sticky note by its card UUID.", .write,
                    board + [Field("title", "New board name."), Field("card", "Sticky note UUID."),
                             Field("text", "Replacement sticky note text."), ink]),
            Command("canvas connect", "Draw a directed arrow between two cards. It never changes task prerequisites.", .write,
                    board + [Field("from", "Source card UUID.", required: true),
                             Field("to", "Destination card UUID.", required: true),
                             Field("label", "Arrow label. Up to 40 characters.")]),
            Command("canvas remove", "Remove an arrow or a card and its attached arrows. Keeps all linked records.", .write,
                    board + [Field("card", "Canvas card UUID."), Field("arrow", "Canvas arrow UUID.")]),
            Command("canvas remember", "Keep a named version of this board's cards, arrows and sticky notes.", .write,
                    board + [Field("name", "Version name. Up to 64 characters.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    func canvas(_ command: String, _ p: Parameters) throws -> Object {
        let service = CanvasService(database: db)
        func summary(_ board: CanvasBoard) -> Object {
            ["id": board.id.uuidString, "title": board.title, "version": board.revision.uuidString,
             "cardCount": board.cards.count, "arrowCount": board.arrows.count, "savedVersions": board.versions.count]
        }
        func present(_ card: CanvasBoard.Card) throws -> Object {
            var data: Object = ["id": card.id.uuidString, "x": card.position.x, "y": card.position.y]
            guard let target = card.reference else {
                data["kind"] = "sticky"
                data["text"] = card.text
                data["ink"] = card.ink.rawValue
                return data
            }
            data["kind"] = target.kind.rawValue
            data["record"] = target.id.uuidString
            if let value = try CanvasCatalog.record(for: target, in: db) {
                data["title"] = value.title
                data["status"] = value.status
                data["link"] = target.address
                data["minutes"] = value.minutes
                data["completed"] = value.completed
                data["count"] = value.count
                data["total"] = value.total
            } else { data["missing"] = true }
            return data
        }
        if command == "canvas list" {
            let query = p.string("query").trimmingCharacters(in: .whitespacesAndNewlines)
            let matching = try db.all(CanvasBoard.self).filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            return p.page(matching, transform: summary)
        }
        if command == "canvas add" {
            let saved = try service.save(CanvasBoard(title: p.string("title")), replacing: nil)
            return summary(saved)
        }
        let original = try fetch(CanvasBoard.self, p.id())
        if command == "canvas show" {
            var data = summary(original)
            data["cards"] = try original.cards.map(present)
            data["arrows"] = try original.arrows.map(Wire.object)
            data["cardWidth"] = CanvasBoard.width
            data["cardHeight"] = CanvasBoard.height
            return data
        }
        guard try p.id("ifVersion") == original.revision else {
            throw DaymarkError("This canvas changed. Read it again before applying this edit.")
        }
        func point() -> CanvasBoard.Point { .init(p.integer("x"), p.integer("y")) }
        var next = original
        var addedCard: UUID?
        var addedArrow: UUID?
        switch command {
        case "canvas place":
            guard p.has("x") == p.has("y") else { throw DaymarkError("Set both x and y, or leave both out.") }
            let place = p.has("x") ? point() : next.freePoint()
            let item: CanvasBoard.Card
            if p.string("kind") == "sticky" {
                guard !p.has("record"), p.has("text") else { throw DaymarkError("A sticky note needs text only.") }
                item = .init(sticky: p.string("text"), ink: CanvasBoard.Ink(rawValue: p.string("ink")) ?? .honey, at: place)
            } else {
                guard !p.has("text"), !p.has("ink"), let kind = WorkReference.Kind(rawValue: p.string("kind")) else {
                    throw DaymarkError("Only sticky notes can have text or color.")
                }
                item = try .init(reference: WorkReference(kind, p.id("record")), at: place)
            }
            next.cards.append(item)
            addedCard = item.id
        case "canvas move": try next.move(p.id("card"), to: point())
        case "canvas connect":
            let arrow = try CanvasBoard.Arrow(from: p.id("from"), to: p.id("to"), label: p.string("label"))
            next.arrows.append(arrow)
            addedArrow = arrow.id
        case "canvas edit":
            if p.has("title") && !p.has("card") && !p.has("text") && !p.has("ink") {
                next.title = p.string("title")
            } else {
                guard !p.has("title"), let id = try p.optionalID("card"), p.has("text") || p.has("ink"),
                      let index = next.cards.firstIndex(where: { $0.id == id && $0.reference == nil }) else {
                    throw DaymarkError("Give this canvas a title, or choose a sticky note and change its text or color.")
                }
                if p.has("text") { next.cards[index].text = p.string("text").trimmingCharacters(in: .whitespacesAndNewlines) }
                if let ink = CanvasBoard.Ink(rawValue: p.string("ink")) { next.cards[index].ink = ink }
            }
        case "canvas remove":
            if let card = try p.optionalID("card"), !p.has("arrow"), next.card(card) != nil {
                next.remove(card)
            } else if let arrow = try p.optionalID("arrow"), !p.has("card"), next.arrows.contains(where: { $0.id == arrow }) {
                next.arrows.removeAll { $0.id == arrow }
            } else { throw DaymarkError("Choose one existing card or arrow on this canvas.") }
        case "canvas remember": try next.remember(p.string("name"))
        default: throw DaymarkError("Unknown canvas operation.")
        }
        let saved = try service.save(next, replacing: original)
        var data = summary(saved)
        data["card"] = addedCard?.uuidString
        data["arrow"] = addedArrow?.uuidString
        return data
    }
}
