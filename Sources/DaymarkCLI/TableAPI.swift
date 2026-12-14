import Foundation
import DaymarkCore

extension Command {
    static var tableTools: [Command] {
        [
            Command("table list", "Only summary findings explicitly shared from Table Lab. No file access or data rows.",
                    .read, Field.paging),
            Command("table show", "Read a shared finding, the pinned column names and up to four values. No filter text, file or raw rows.",
                    .read, [.id])
        ]
    }
}

extension DaymarkAPI {
    func tables(_ command: String, _ p: Parameters) throws -> Object {
        func result(_ value: TableFinding, detail: Bool) throws -> Object {
            var row: Object = ["id": value.id.uuidString, "title": value.title,
                               "statistic": value.query.statistic.rawValue, "value": value.total,
                               "contributing": value.count, "hasFilter": value.query.filter != nil]
            if detail {
                row["grouping"] = value.query.grouping.rawValue
                row["column"] = value.query.group
                if let measure = value.query.measure { row["measure"] = measure }
                row["selectedGroup"] = value.group != nil
                row["values"] = try value.marks.map(Wire.object)
                row["excluded"] = value.excluded
                row["filtered"] = value.filtered
                row["revision"] = value.sourceID.uuidString
            }
            return row
        }
        let list = try db.all(TableWorkbook.self).flatMap(\.findings).filter(\.shared)
        switch command {
        case "table list":
            let offset = p.integer("offset"), limit = p.integer("limit", 50)
            let items = try list.dropFirst(offset).prefix(limit).map { try result($0, detail: false) }
            var row: Object = ["items": items, "total": list.count]
            if offset + items.count < list.count { row["nextOffset"] = offset + items.count }
            return row
        case "table show":
            let id = try p.id()
            guard let found = list.first(where: { $0.id == id }) else {
                throw DaymarkError("Finding missing or unavailable. Check the findings shared in Table Lab.")
            }
            return try result(found, detail: true)
        default: throw DaymarkError("Unknown table command.")
        }
    }
}
