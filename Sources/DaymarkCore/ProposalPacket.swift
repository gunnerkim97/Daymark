import Foundation
import CoreFoundation

/// The same data-only packet is accepted in the app, CLI and MCP server.
/// Restrict each operation to an explicit allowlist before decoding values.
public enum ProposalPacket {
    public static let byteLimit = 128 * 1024
    public static func decode(_ bytes: Data) throws -> ProposalDraft {
        guard bytes.count <= byteLimit, let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw DaymarkError("Paste a single JSON proposal of up to 128 KB.")
        }
        return try parse(root)
    }

    public static func parse(_ root: [String: Any]) throws -> ProposalDraft {
        guard Set(root.keys) == ["requestID", "title", "author", "reason", "changes"],
              let raw = root["requestID"] as? String, let id = UUID(uuidString: raw),
              let title = root["title"] as? String, let author = root["author"] as? String,
              let reason = root["reason"] as? String, let rows = root["changes"] as? [[String: Any]],
              (1...ChangeProposal.limit).contains(rows.count) else {
            throw DaymarkError("Include a UUID requestID, title, author, reason and 1 to 20 changes.")
        }
        guard try JSONSerialization.data(withJSONObject: root, options: [.withoutEscapingSlashes]).count <= byteLimit else {
            throw DaymarkError("The proposal exceeds 128 KB.")
        }
        let changes = try rows.enumerated().map { index, raw -> ProposalDraft.Change in
            do { return try change(raw) }
            catch { throw DaymarkError("Change \(index + 1). " + error.localizedDescription) }
        }
        return ProposalDraft(id: id, title: title, author: author, reason: reason, changes: changes)
    }

    private static func change(_ raw: [String: Any]) throws -> ProposalDraft.Change {
        guard let key = raw["key"] as? String, let name = raw["action"] as? String,
              let kind = ChangeProposal.Operation(rawValue: name) else {
            throw DaymarkError("Specify a key and one of createProject, createTask, editTask or appendNote.")
        }
        func optional(_ name: String) throws -> String? {
            guard let value = raw[name] else { return nil }
            guard let value = value as? String else { throw DaymarkError("Expected text in \(name).") }
            return value
        }
        func string(_ name: String) throws -> String {
            guard let value = try optional(name) else { throw DaymarkError("Missing \(name).") }
            return value
        }
        func integer(_ name: String, _ range: ClosedRange<Int>) throws -> Int? {
            guard let value = raw[name] else { return nil }
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  let integer = Int(exactly: n.doubleValue), range.contains(integer) else {
                throw DaymarkError("Use a whole number in \(range) for \(name).")
            }
            return integer
        }
        func date(_ name: String) throws -> Date? {
            guard let value = try optional(name) else { return nil }
            guard let date = TaskCapture.date(value, calendar: Calendar(identifier: .gregorian)) else {
                throw DaymarkError("Use YYYY-MM-DD for \(name).")
            }
            return date
        }
        func minute() throws -> Int? {
            guard let value = try optional("time") else { return nil }
            let parts = value.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ $0.utf8.count == 2 && $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute) else {
                throw DaymarkError("Use HH:mm for the start time.")
            }
            return hour * 60 + minute
        }
        func list(_ name: String) throws -> [String] {
            guard let value = raw[name] else { return [] }
            guard let array = value as? [String], array.count <= 12 else {
                throw DaymarkError("Use an array of up to 12 strings for \(name).")
            }
            return array
        }
        func task() throws -> ProposalDraft.TaskDelta {
            try .init(title: optional("title"), day: date("day"), minute: minute(),
                      duration: integer("duration", 1...1440), deadline: date("deadline"),
                      priority: integer("priority", 0...3), tags: list("tags"),
                      project: optional("project"), after: list("after"))
        }
        func identity() throws -> UUID {
            guard let id = try UUID(uuidString: string("id")) else { throw DaymarkError("Use an existing record UUID.") }
            return id
        }
        func allow(_ fields: [String]) throws {
            let valid = Set(fields + ["key", "action", "reason"])
            guard raw.keys.allSatisfy(valid.contains) else {
                throw DaymarkError("Unsupported fields for \(name).")
            }
        }
        let fields = ["title", "day", "time", "duration", "deadline", "priority", "tags", "project", "after"]
        let action: ProposalDraft.Action
        switch kind {
        case .createProject:
            try allow(["title"])
            action = try .createProject(string("title"))
        case .createTask:
            try allow(fields)
            _ = try string("title")
            action = try .createTask(task())
        case .editTask:
            try allow(fields + ["id", "ifVersion"])
            action = try .editTask(identity(), version: string("ifVersion"), task())
        case .appendNote:
            try allow(["id", "ifVersion", "text"])
            action = try .appendNote(identity(), version: string("ifVersion"), text: string("text"))
        }
        return try .init(key, reason: optional("reason") ?? "", action)
    }

    /// One shallow object schema avoids unions at the tool boundary.
    public static var changeSchema: [String: Any] {
        func text(_ help: String, _ limit: Int) -> [String: Any] {
            ["type": "string", "description": help, "maxLength": limit]
        }
        let fields: [String: Any] = [
            "key": ["type": "string", "pattern": "^[a-z][a-z0-9_-]{0,31}$", "description": "Unique local key."],
            "action": ["type": "string", "enum": ChangeProposal.Operation.allCases.map(\.rawValue)],
            "reason": text("Optional explanation for this row.", 300),
            "title": text("Required for new tasks and projects. Optional title for editTask.", 240),
            "id": text("Existing task or plain note UUID. Required for editTask and appendNote.", 36),
            "ifVersion": text("Required for editTask and appendNote. Use task show or note show.", 64),
            "day": text("Task planned date, YYYY-MM-DD.", 10),
            "deadline": text("Task deadline, YYYY-MM-DD.", 10),
            "time": text("HH:mm. Requires a planned day.", 5),
            "priority": ["type": "integer", "minimum": 0, "maximum": 3],
            "duration": ["type": "integer", "minimum": 1, "maximum": 1440, "description": "Minutes."],
            "tags": ["type": "array", "maxItems": 12, "items": text("Task tag to add, without #.", 64)],
            "project": text("Active project UUID or earlier createProject key.", 36),
            "after": ["type": "array", "maxItems": 12, "items": text("Prerequisite task UUID or earlier task key.", 36)],
            "text": text("Required only for appendNote. Does not replace the original body.", 4000)
        ]
        return ["type": "array", "minItems": 1, "maxItems": ChangeProposal.limit,
                "description": "One row per affected record. Put prerequisites first. Only task actions accept schedule, project, tags or after.",
                "items": ["type": "object", "properties": fields, "required": ["key", "action"], "additionalProperties": false]]
    }

    public static func example(day: Date, requestID: UUID = UUID()) -> String {
        let date = AgentUsageReport.dayKey(day, calendar: Calendar(identifier: .gregorian))
        return """
        {
          "requestID": "\(requestID.uuidString)",
          "title": "Prepare the photo selection",
          "author": "Example",
          "reason": "Review the shortlist before sending the proof.",
          "changes": [
            {
              "key": "select",
              "action": "createTask",
              "title": "Select six photographs",
              "day": "\(date)",
              "duration": 35,
              "tags": ["studio"]
            },
            {
              "key": "proof",
              "action": "createTask",
              "title": "Send the selection for proofing",
              "duration": 15,
              "after": ["select"]
            }
          ]
        }
        """
    }
}
