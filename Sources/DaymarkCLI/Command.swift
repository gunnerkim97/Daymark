import Foundation
import DaymarkCore
import CryptoKit

typealias Object = [String: Any]

enum Wire {
    static func data(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    }

    static func object<T: Encodable>(_ value: T) throws -> Object {
        guard let dict = try JSONSerialization.jsonObject(with: Database.encoder().encode(value)) as? Object else {
            throw DaymarkError("Expected a record.")
        }
        return dict
    }

    static func digest<T: Encodable>(_ value: T) throws -> String {
        if let question = value as? ResearchQuestion {
            var json = try object(question)
            json["reviewedIDs"] = question.reviewedIDs.map(\.uuidString).sorted()
            return SHA256.hash(data: try data(json)).map { String(format: "%02x", $0) }.joined()
        }
        return SHA256.hash(data: try Database.encoder().encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    static func send(_ object: Object, to handle: FileHandle = .standardOutput) throws {
        var bytes = try data(object)
        bytes.append(10)
        try handle.write(contentsOf: bytes)
    }

    static func bool(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    static func integer(_ value: Any) -> Int? {
        guard !bool(value), let number = value as? NSNumber,
              abs(number.doubleValue) <= 9_007_199_254_740_991,
              let integer = Int(exactly: number.doubleValue) else { return nil }
        return integer
    }
}

/// The same declarations validate CLI flags and JSON and describe the MCP tools.
struct Field {
    enum Kind: String { case string, boolean, integer, number, array, proposalChanges }
    let name: String
    let kind: Kind
    let help: String
    let required: Bool
    let options: [String]
    let bounds: ClosedRange<Int>?

    init(_ name: String, _ help: String, _ kind: Kind = .string, required: Bool = false,
         options: [String] = [], bounds: ClosedRange<Int>? = nil) {
        self.name = name
        self.help = help
        self.kind = kind
        self.required = required
        self.options = options
        self.bounds = bounds
    }

    var schema: Object {
        if kind == .proposalChanges { return ProposalPacket.changeSchema }
        var object: Object = ["type": kind.rawValue, "description": help]
        if !options.isEmpty { object["enum"] = options }
        if let bounds { object["minimum"] = bounds.lowerBound; object["maximum"] = bounds.upperBound }
        if kind == .array { object["items"] = ["type": "string"]; object["maxItems"] = 512 }
        if kind == .string {
            if required { object["minLength"] = 1 }
            object["maxLength"] = 240_000
        }
        return object
    }

    func parse(_ string: String) throws -> Any {
        switch kind {
        case .proposalChanges:
            guard let data = string.data(using: .utf8), data.count <= ProposalPacket.byteLimit else { break }
            return try JSONSerialization.jsonObject(with: data)
        case .string: return string
        case .array:
            return string.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        case .integer: if let n = Int(string) { return n }
        case .number: if let n = Double(string), n.isFinite { return n }
        case .boolean: if let b = Bool(string) { return b }
        }
        throw DaymarkError("Expected \(kind.rawValue) for --\(name).")
    }

    func validate(_ value: Any) throws -> Any {
        switch kind {
        case .proposalChanges:
            guard let rows = value as? [Object], (1...ChangeProposal.limit).contains(rows.count) else { break }
            return rows
        case .string:
            guard let text = value as? String, text.count <= 240_000,
                  !required || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
            guard options.isEmpty || options.contains(text) else {
                throw DaymarkError("Choose \(name) from \(options.joined(separator: ", ")).")
            }
            return text
        case .array:
            guard let list = value as? [String], list.count <= 512, list.allSatisfy({ $0.count <= 4_000 }) else { break }
            return list
        case .boolean:
            if Wire.bool(value), let flag = value as? Bool { return flag }
        case .integer:
            guard let integer = Wire.integer(value) else { break }
            if let bounds, !bounds.contains(integer) {
                throw DaymarkError("\(name) must be in \(bounds.lowerBound)...\(bounds.upperBound).")
            }
            return integer
        case .number:
            if !Wire.bool(value), let n = value as? NSNumber, n.doubleValue.isFinite { return n.doubleValue }
        }
        throw DaymarkError("Invalid \(name). \(help)")
    }

    static let id = Field("id", "Record UUID.", required: true)
    static let task = Field("task", "Linked task UUID.")
    static let note = Field("note", "Note UUID.")
    static let query = Field("query", "Search text.")
    static let title = Field("title", "Title.", required: true)
    static let day = Field("day", "Local YYYY-MM-DD, today or tomorrow.")
    static let version = Field("ifVersion", "Reject a stale edit using the version from the last read.")
    static let paging = [
        Field("limit", "Page size. Defaults to 50.", .integer, bounds: 1...200),
        Field("offset", "Number of matching records to skip.", .integer, bounds: 0...10_000_000)
    ]
}

struct Command {
    enum Access { case read, write, model, cliOnly, proposal }
    let command: String
    let summary: String
    let access: Access
    let fields: [Field]

    init(_ command: String, _ summary: String, _ access: Access = .read, _ fields: [Field] = []) {
        self.command = command
        self.summary = summary
        self.access = access
        self.fields = fields
    }

    var toolName: String { "daymark_" + command.replacingOccurrences(of: " ", with: "_") }

    var definition: Object {
        let schema: Object = [
            "type": "object",
            "properties": Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.schema) }),
            "required": fields.filter(\.required).map(\.name),
            "additionalProperties": false
        ]
        let annotations = ["readOnlyHint": access == .read, "openWorldHint": access == .model,
                           "destructiveHint": access != .read && access != .proposal && !command.hasSuffix(" add"),
                           "idempotentHint": access == .read]
        return ["name": toolName, "description": summary, "inputSchema": schema, "annotations": annotations]
    }

    func validate(_ raw: Object) throws -> Parameters {
        let names = Set(fields.map(\.name))
        if let unknown = raw.keys.first(where: { !names.contains($0) }) {
            throw DaymarkError("Unknown field \(unknown) for \(command).")
        }
        var result: Object = [:]
        for field in fields {
            if let value = raw[field.name] { result[field.name] = try field.validate(value) }
            else if field.required { throw DaymarkError("Missing \(field.name). \(field.help)") }
        }
        return Parameters(values: result)
    }

    static var all: [Command] { workspace + tasks + taskViews + batch + library + meetings + planner + agents + routines + research + recall + division + projectPlans + briefing + workerReports + paths + rescheduling + decisions + workspaceMap + readingQueue + playbooks + answerComparisons + connectionHistory + habits + handoff + people + goals + canvases + proposals + proofs + tableTools + rehearsal + deskTools + shows + questionTools + fileClaims + listening + transformTools + writingTools + memoryTools + workshopTools + beforeTools + dispatchTools + updateTools + paperReturnTools + briefReviewTools + waitTools + [Command("trial summary", "Outcome counts for one explicitly approved, revealed trial. Requires its exact ID. No labels, text, usage or run links.", .read, [.id]), Command("returns status", "Count shared return windows, reported ready marks and overnight pairs. No titles, task IDs or times.", .read), Command("days status", "Count plans, pinned breaks and first choices explicitly shared with tools. No names, dates or schedules.", .read), Command("watchlist status", "Count accessible Watchlist sources, saved versions and pending changes. No text or links.", .read)] }
}

struct Parameters {
    let values: Object
    func has(_ key: String) -> Bool { values[key] != nil }
    func string(_ key: String, _ fallback: String = "") -> String { values[key] as? String ?? fallback }
    func integer(_ key: String, _ fallback: Int = 0) -> Int { values[key] as? Int ?? fallback }
    func flag(_ key: String, _ fallback: Bool = false) -> Bool { values[key] as? Bool ?? fallback }
    func list(_ key: String) -> [String] { values[key] as? [String] ?? [] }
    func id(_ key: String = "id") throws -> UUID {
        guard let id = UUID(uuidString: string(key)) else { throw DaymarkError("Expected a UUID for \(key).") }
        return id
    }
    func optionalID(_ key: String, clearable: Bool = false) throws -> UUID? {
        if !has(key) || (clearable && string(key) == "none") { return nil }
        return try id(key)
    }
    func ids(_ key: String) throws -> [UUID] {
        try list(key).map {
            guard let id = UUID(uuidString: $0) else { throw DaymarkError("Expected UUIDs in \(key).") }
            return id
        }
    }
    func day(_ key: String = "day", fallback: String = "today") throws -> Date {
        let calendar = Calendar(identifier: .gregorian)
        let text = string(key, fallback)
        let today = calendar.startOfDay(for: Date())
        switch text {
        case "today": return today
        case "tomorrow": return Planner(calendar: calendar).addingDays(1, to: today)
        case "yesterday": return Planner(calendar: calendar).addingDays(-1, to: today)
        default:
            if let day = TaskCapture.date(text, calendar: calendar),
               AgentUsageReport.dayKey(day, calendar: calendar) == text { return day }
            throw DaymarkError("Use YYYY-MM-DD, today, tomorrow or yesterday for \(key).")
        }
    }
    func minute(_ key: String, fallback: String = "", midnight: Bool = false) throws -> Int {
        let text = string(key, fallback)
        if midnight && text == "24:00" { return 1440 }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isNumber) }), let h = Int(parts[0]), let m = Int(parts[1]),
              (0..<24).contains(h), (0..<60).contains(m) else {
            throw DaymarkError("Use local 24-hour HH:mm for \(key).")
        }
        return h * 60 + m
    }
    func checkVersion<T: Encodable>(_ item: T) throws {
        if has("ifVersion"), try Wire.digest(item) != string("ifVersion") {
            throw DaymarkError("The record changed. Read it again before applying this edit.")
        }
    }
    func page<T>(_ records: [T], transform: (T) throws -> Object) rethrows -> Object {
        let start = integer("offset"), limit = integer("limit", 50)
        let slice = records.dropFirst(start).prefix(limit)
        var result: Object = ["items": try slice.map(transform), "total": records.count]
        if start + slice.count < records.count { result["nextOffset"] = start + slice.count }
        return result
    }
}

struct DaymarkAPI {
    let db: Database
    let allowModels: Bool

    func fetch<T: Record>(_ type: T.Type, _ id: UUID) throws -> T {
        guard let value = try db.get(type, id: id) else { throw DaymarkError("No \(T.kind) with that UUID.") }
        return value
    }
    func perform(_ operation: Command, _ input: Parameters) async throws -> Object {
        if operation.access == .model && !allowModels {
            throw DaymarkError("Model calls require --allow-models and a saved connection.")
        }
        try Task.checkCancellation()
        let command = operation.command
        switch command.split(separator: " ").first {
        case "updates": return try Wire.object(DecisionUpdateService(database: db).sharedCounts())
        case "before": return try Wire.object(BeforeService(database: db).sharedCounts())
        case "waits": return try waits(command, input)
        case "trial": return try Wire.object(TrialService(db).sharedSummary(id: input.id()))
        case "days": return try Wire.object(TogetherService(db).sharedCounts())
        case "returns": return try Wire.object(ReturnService(db).sharedCounts())
        case "dispatch": return try Wire.object(ErrandService(database: db).counts())
        case "requirements": return try Wire.object(BriefReviewService(database: db).sharedCounts())
        case "paper": return try Wire.object(PaperReturnService(database: db).sharedTotals())
        case "watchlist": return try Wire.object(WatchStatus(database: db))
        case "memory": return try await memory(command, input)
        case "view": return try view(command, input)
        case "batch": return try batch(command, input)
        case "replan": return try replan(command, input)
        case "compare": return try await comparison(command, input)
        case "playbook": return try playbook(command, input)
        case "rehearsal": return try rehearsal(command, input)
        case "show": return try show(command, input)
        case "claim": return try fileClaims(command, input)
        case "question": return try questions(command, input)
        case "writing": return try writing(command, input)
        case "people": return try people(command, input)
        case "proposal": return try proposal(command, input)
        case "handoff": return try handoff(command, input)
        case "canvas": return try canvas(command, input)
        case "listen": return try listening(command, input)
        case "proof": return try proofs(command, input)
        case "transform": return try transforms(command, input)
        case "table": return try tables(command, input)
        case "workshop": return try workshop(command)
        case "desk": return try desks(command, input)
        case "habit": return try habit(command, input)
        case "goal": return try goals(command, input)
        case "connection": return try connectionHistory(command, input)
        case "reading": return try readingQueue(command, input)
        case "map": return try workspaceMap(command, input)
        case "decision": return try decision(command, input)
        case "path": return try taskPath(input)
        case "worker": return try await worker(command, input)
        case "brief": return try brief(command, input)
        case "outline": return try projectPlan(command, input)
        case "split": return try divide(command, input)
        case "task", "project": return try task(command, input)
        case "plan": return try plan(command, input)
        case "meeting": return try meeting(command, input)
        case "note", "graph": return try library(command, input)
        case "agent", "usage": return try await agent(command, input)
        case "research": return try research(command, input)
        case "routine": return try await routine(command, input)
        default: return try workspace(command, input)
        }
    }
}
