import Foundation
import DaymarkCore

/// The server advertises two read-only entry points in compact mode. Neither
/// performs a separate lookup in Command.all. Search, schemas and execution
/// all use the same prefiltered catalog supplied by MCPOptions.
enum CompactReads {
    static let find = "daymark_find"
    static let read = "daymark_read"
    static let names = [find, read]
    private static let pageSize = 8
    private static let queryLimit = 160
    private static let maxOffset = 100_000

    static let instructions = """
    Only daymark_find and daymark_read are callable. Search for a read operation with daymark_find.
    Search by exact returned name for its inputSchema. Then pass that name and arguments to daymark_read.
    """

    static var definitions: [Object] {
        func definition(_ name: String, _ summary: String, _ properties: Object, required: [String] = []) -> Object {
            ["name": name, "description": summary,
             "inputSchema": ["type": "object", "properties": properties, "required": required,
                             "additionalProperties": false] as Object,
             "annotations": ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false]]
        }
        return [
            definition(find, "Browse up to eight permitted reads. Search words or an exact operation name for its input schema.", [
                "query": ["type": "string", "maxLength": queryLimit] as Object,
                "offset": ["type": "integer", "minimum": 0, "maximum": maxOffset] as Object
            ]),
            definition(read, "Run one permitted read by exact name. Use daymark_find to check arguments first.", [
                "name": ["type": "string", "minLength": 1, "maxLength": queryLimit] as Object,
                "arguments": ["type": "object"]
            ], required: ["name"])
        ]
    }

    static func search(_ request: Object, in tools: [Command]) throws -> Object {
        guard request.keys.allSatisfy({ $0 == "query" || $0 == "offset" }),
              let raw = (request["query"] ?? "") as? String, raw.count <= queryLimit,
              let offset = Wire.integer(request["offset"] ?? 0), (0...maxOffset).contains(offset) else {
            throw DaymarkError("Use an optional query up to \(queryLimit) characters and a nonnegative integer offset up to \(maxOffset).")
        }
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let exact = query.hasPrefix("daymark_")
        let hits = tools.filter { tool in
            guard tool.access == .read else { return false }
            if exact { return tool.toolName == query }
            let line = (tool.command + " " + tool.toolName + " " + tool.summary).lowercased()
            return words.allSatisfy { line.contains($0) }
        }
        let rows: [Object] = hits.dropFirst(offset).prefix(pageSize).map { tool in
            var row: Object = ["name": tool.toolName, "description": tool.summary]
            if hits.count == 1 { row["inputSchema"] = tool.definition["inputSchema"] }
            return row
        }
        var result: Object = ["matches": rows, "total": hits.count]
        if offset + rows.count < hits.count { result["nextOffset"] = offset + rows.count }
        return result
    }

    static func resolve(_ request: Object, in tools: [Command]) throws -> (Command, Object) {
        guard request.keys.allSatisfy({ $0 == "name" || $0 == "arguments" }),
              let name = request["name"] as? String, name.count <= queryLimit,
              let tool = tools.first(where: { $0.access == .read && $0.toolName == name }),
              let arguments = (request["arguments"] ?? Object()) as? Object else {
            throw DaymarkError("Supply one name from daymark_find and an optional arguments object.")
        }
        return (tool, arguments)
    }
}
