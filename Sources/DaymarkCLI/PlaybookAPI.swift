import DaymarkCore
import Foundation

extension Command {
    static var playbooks: [Command] {
        let definition: [Field] = [
            .title, Field("body", "Prompt with optional inputs such as {{Goal}}, {{Minutes:number}} and {{Due:date}}.", required: true),
            Field("role", "Role for the filled draft.", required: true, options: AgentRole.allCases.map(\.rawValue))
        ]
        return [
            Command("playbook list", "Find reusable prompts by title or role. Includes built-in starters.", .read, [.query] + Field.paging),
            Command("playbook show", "Read a playbook and its named inputs.", .read, [.id]),
            Command("playbook add", "Save a prompt and role without attachments or connection settings.", .write, definition),
            Command("playbook update", "Replace a custom playbook after checking its version.", .write,
                    [.id, Field("ifVersion", "Version from playbook show.", required: true)] + definition),
            Command("playbook preview", "Fill a reusable prompt and inspect the full proposed message locally. Never calls a model.", .read, [
                .id, .version, Field("values", "Use one Name=value string for each input. Use JSON for commas.", .array),
                .task, Field("noteIDs", "Up to six distinct note UUIDs to include.", .array),
                Field("profile", "Optional saved connection for a reviewed handoff to agent run.")
            ])
        ]
    }
}

extension DaymarkAPI {
    func playbook(_ name: String, _ p: Parameters) throws -> Object {
        let store = PlaybookStore(database: db)
        func describe(_ item: Playbook, includeBody: Bool = true) throws -> Object {
            let fields = try PromptTemplate(item.body).fields
            var result: Object = [
                "id": item.id.uuidString, "title": item.title, "role": item.role.rawValue,
                "starter": item.isExample, "version": try Wire.digest(item), "inputs": try fields.map(Wire.object)
            ]
            if includeBody { result["body"] = item.body }
            return result
        }
        if name == "playbook list" {
            let query = p.string("query")
            let entries = try db.all(Playbook.self) + Playbook.examples
            let matches = entries.filter { query.isEmpty || $0.title.localizedStandardContains(query) ||
                $0.role.label.localizedStandardContains(query) }
            return try p.page(matches) { try describe($0, includeBody: false) }
        }
        if name == "playbook add" || name == "playbook update" {
            let original = name == "playbook update" ? try store.get(p.id()) : nil
            if let original { try p.checkVersion(original) }
            var item = original ?? Playbook()
            item.title = p.string("title")
            item.body = p.string("body")
            item.role = AgentRole(rawValue: p.string("role")) ?? .assistant
            return try describe(store.save(item, replacing: original))
        }
        return try db.transaction {
            let item = try store.get(p.id())
            try p.checkVersion(item)
            if name == "playbook show" { return try describe(item) }
            guard name == "playbook preview" else { throw DaymarkError("Unknown playbook action.") }
            var values: [String: String] = [:]
            for pair in p.list("values") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2, values[String(parts[0])] == nil else {
                    throw DaymarkError("Supply each input once, in Name=value form.")
                }
                values[String(parts[0])] = String(parts[1])
            }
            var request = try item.request(values: values)
            request.taskID = try p.optionalID("task")
            request.noteIDs = try p.ids("noteIDs")
            request.profileID = try p.optionalID("profile")
            let service = AgentService(database: db)
            var output = try agentPreview(request, service: service)
            var args: Object = ["prompt": request.prompt, "role": request.role.rawValue]
            args["task"] = request.taskID?.uuidString
            if !request.noteIDs.isEmpty { args["noteIDs"] = request.noteIDs.map(\.uuidString) }
            args["profile"] = request.profileID?.uuidString
            args["digest"] = output["digest"]
            output["request"] = args
            output["version"] = try Wire.digest(item)
            return output
        }
    }
}

private struct ReviewReceipt: Encodable {
    let request: AgentRequest
    let message: String
    let profile: AgentProfile
    let memory: String?
}

extension DaymarkAPI {
    func reviewedMessage(_ request: AgentRequest, service: AgentService,
                         session: AgentRequestReview? = nil) throws -> (AgentRequestReview, String) {
        let review = try session ?? service.review(request)
        guard let profile = review.profile, profile.id == request.profileID else {
            throw DaymarkError("Choose an available connection before sending.")
        }
        return (review, try Wire.digest(ReviewReceipt(request: request, message: review.message, profile: profile,
                                                      memory: review.memoryDigest)))
    }

    func agentPreview(_ request: AgentRequest, service: AgentService, session: AgentRequestReview? = nil) throws -> Object {
        guard request.profileID != nil else { return ["message": try service.message(for: request)] }
        let (review, digest) = try reviewedMessage(request, service: service, session: session)
        var output: Object = ["message": review.message, "digest": digest]
        output["destination"] = review.profile?.destination
        output["model"] = review.profile?.modelLabel
        if let receipt = review.memory?.receipt, let project = receipt.project {
            output["briefing"] = ["project": project.uuidString, "claims": receipt.selections.count,
                                  "estimatedTokens": receipt.estimatedTokens, "budget": receipt.budget,
                                  "conflicts": receipt.selections.filter(\.conflicting).count] as Object
        }
        return output
    }
}
