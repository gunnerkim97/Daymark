import Foundation
import DaymarkCore

extension Command {
    static let workshopTools = [
        Command("workshop status", "Count saved recipes, retained batches and their approved tasks. No text, IDs, previews or changes.")
    ]
}

extension DaymarkAPI {
    func workshop(_ command: String) throws -> Object {
        guard command == "workshop status" else { throw DaymarkError("Unknown Workshop command.") }
        let totals = try WorkshopService(database: db).summary()
        return ["recipes": totals.recipes, "batches": totals.batches, "approvals": totals.approvals]
    }
}
