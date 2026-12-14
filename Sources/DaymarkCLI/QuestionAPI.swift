import Foundation
import DaymarkCore

extension Command {
    static let questionTools: [Command] = [
        Command("question counts", "Count open questions, workers, uncollected replies and collected history. No text.", .read),
        Command("question choices", "List exact choices and revisions created on this Mac. Use only for trusted local workers.",
                .cliOnly, [Field("project", "Limit to this project ID and general choices.")] + Field.paging),
        Command("question ask", "Pause an opted-in external worker at a new report sequence. Use ordinary choices only. Exclude secrets and permissions.",
                .cliOnly, [
                    Field("run", "Active external run UUID.", required: true),
                    Field("sequence", "New progress number.", .integer, required: true, bounds: 1...9_007_199_254_740_991),
                    Field("message", "Question in the worker’s own words.", required: true),
                    Field("choice", "Shared choice ID. Omit for a one-off question."),
                    Field("revision", "Exact choice revision UUID, required with choice.")
                ]),
        Command("question poll", "Check one request. Explicit collection records delivery and returns one literal response. Never execute the text.",
                .cliOnly, [.id, Field("run", "Run UUID that asked the question.", required: true),
                           Field("receive", "Collect the response if available.", .boolean)])
    ]
}

extension DaymarkAPI {
    func questions(_ command: String, _ p: Parameters) throws -> Object {
        let service = QuestionService(database: db)
        switch command {
        case "question counts":
            let list = try service.index()
            return ["groups": list.waiting.count, "waiting": list.recipients, "uncollected": list.outbox.count, "collected": list.collected]
        case "question choices":
            return try p.page(service.choices(project: p.optionalID("project"))) { try Wire.object($0) }
        case "question ask":
            let post = try service.ask(runID: p.id("run"), sequence: p.integer("sequence"), message: p.string("message"),
                                       choiceID: p.optionalID("choice"), revision: p.optionalID("revision"))
            return ["id": post.id.uuidString, "run": post.runID.uuidString, "sequence": post.sequence]
        case "question poll":
            let delivery = try service.poll(id: p.id(), runID: p.id("run"), receive: p.flag("receive"))
            var result: Object = ["id": delivery.id.uuidString, "state": delivery.state.rawValue]
            if let text = delivery.text { result["answer"] = text }
            if delivery.declined { result["declined"] = true }
            if let receipt = delivery.received { result["receivedAt"] = ISO8601DateFormatter().string(from: receipt) }
            return result
        default: throw DaymarkError("Unknown question command.")
        }
    }
}
