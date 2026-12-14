import Foundation

/// A saved recipe contains prose only. Tasks, notes, providers and filled
/// values belong to an individual draft and never follow the recipe.
public struct Playbook: Record {
    public static let kind = "playbook"
    public var id = UUID()
    public var title: String
    public var role: AgentRole
    public var body: String

    public init(title: String = "", role: AgentRole = .assistant, body: String = "") {
        self.title = title
        self.role = role
        self.body = body
    }

    private init(_ key: Int, _ title: String, _ role: AgentRole, _ body: String) {
        self.init(title: title, role: role, body: body)
        id = UUID(uuidString: "81840FCA-5883-41BC-9283-50910E00000\(key)")!
    }

    public static let examples: [Playbook] = [
        Playbook(1, "Plan a focus block", .planner,
            "I have {{Minutes:number}} minutes to {{Goal}}. Give me a first action I can start in two minutes, an ordered checklist and one clear stopping point. Keep the total within {{Minutes:number}} minutes."),
        Playbook(2, "Check the evidence", .researcher,
            "What do the supplied notes tell us about {{Question}}? Give one short quotation and its source title for each supported claim. Separate disagreements from gaps. If the material is insufficient, say what to look for next."),
        Playbook(3, "Write a handoff", .writer,
            "Write a short handoff to {{Audience}}. Open with the current state of the work, then list the decisions and loose ends separately. Make the next action due by {{Due:date}} clear. Leave unknown owners and dates open."),
        Playbook(4, "Find the weak spot", .reviewer,
            "Imagine {{Outcome}} has fallen through. Work backwards from the most likely reason. Name the assumption it depended on, the earliest warning sign and one inexpensive way to test it this week."),
        Playbook(5, "Compare two paths", .assistant,
            "Compare {{Option A}} and {{Option B}} for {{Goal}}. Put effort, reversibility and uncertainty in a small table. State the trade-off behind your recommendation and what evidence could change it.")
    ]
    public var isExample: Bool { Self.examples.contains { $0.id == id } }

    public func validated() throws -> Playbook {
        var copy = self
        copy.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.title.isEmpty, copy.title.count <= 80, copy.title.utf8.count <= 1024,
              copy.title.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw DaymarkError("Give the playbook a one-line title of up to 80 characters.")
        }
        _ = try PromptTemplate(copy.body)
        return copy
    }

    public func request(values: [String: String], replacing draft: AgentRequest = AgentRequest(prompt: "")) throws -> AgentRequest {
        var result = draft
        result.prompt = try PromptTemplate(body).fill(values)
        result.role = role
        return result
    }
}

public struct PlaybookStore {
    let database: Database
    public init(database: Database) { self.database = database }

    public func get(_ id: UUID) throws -> Playbook {
        if let example = Playbook.examples.first(where: { $0.id == id }) { return example }
        guard let item = try database.get(Playbook.self, id: id) else { throw DaymarkError("That playbook is no longer available.") }
        return item
    }

    @discardableResult
    public func save(_ item: Playbook, replacing original: Playbook? = nil) throws -> Playbook {
        let value = try item.validated()
        guard !value.isExample else { throw DaymarkError("Save your own copy of this starter.") }
        return try database.transaction {
            guard (original == nil || original?.id == value.id),
                  try database.get(Playbook.self, id: value.id) == original else {
                throw DaymarkError("This playbook changed elsewhere. Open it again before saving.")
            }
            try database.save(value)
            return value
        }
    }

    public func delete(_ item: Playbook) throws {
        try database.transaction {
            guard !item.isExample, try database.get(Playbook.self, id: item.id) == item else {
                throw DaymarkError("This playbook is unavailable or has changed.")
            }
            try database.delete(Playbook.self, id: item.id)
        }
    }
}
