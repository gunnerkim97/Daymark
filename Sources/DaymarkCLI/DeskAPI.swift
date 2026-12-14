import DaymarkCore
import Foundation

extension Command {
    static let deskTools: [Command] = [
        Command("desk list", "Read desk names and resource counts only for desks explicitly shared with tools. Cannot open them.", .read, Field.paging),
        Command("desk show", "Inspect counts for a shared desk. No addresses, filenames, instructions or file access.", .read, [.id])
    ]
}

extension DaymarkAPI {
    func desks(_ command: String, _ p: Parameters) throws -> Object {
        func summary(_ desk: WorkDesk) -> Object {
            ["id": desk.id.uuidString, "title": desk.title, "websites": desk.count(.website),
             "documents": desk.count(.document), "folders": desk.count(.folder),
             "hasLayout": desk.layout != nil, "hasDestination": desk.start != nil]
        }
        if command == "desk show" {
            guard let desk = try db.get(WorkDesk.self, id: p.id()), desk.discloseSummary else {
                throw DaymarkError("No shared desk with this ID.")
            }
            return summary(desk)
        }
        guard command == "desk list" else { throw DaymarkError("Unknown desk command.") }
        let list = try db.all(WorkDesk.self).filter(\.discloseSummary)
        let offset = p.integer("offset")
        let items = list.dropFirst(offset).prefix(p.integer("limit", 50)).map(summary)
        var result: Object = ["items": items, "total": list.count]
        if offset + items.count < list.count { result["nextOffset"] = offset + items.count }
        return result
    }
}
