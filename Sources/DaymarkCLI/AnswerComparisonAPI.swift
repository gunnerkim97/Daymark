import DaymarkCore
import Foundation

extension Command {
    static var answerComparisons: [Command] {
        let answers = Field("answers", "Two to four completed worker run UUIDs from the same task or team assignment. Use UUID:start:count for a passage (zero-based character offsets). Defaults to the first 2,500 characters.", .array, required: true)
        let fields = [
            answers, Field("profile", "Saved connection UUID.", required: true),
            Field("goal", "Synthesis goal. Defaults to brief.", options: AnswerComparison.Goal.allCases.map(\.rawValue)),
            Field("focus", "Optional guidance sent with the selected passages, up to 600 characters.")
        ]
        return [
            Command("compare show", "Read labeled answer passages, links to the originals and usage coverage locally.", .read,
                    [answers, Field("find", "Count case-insensitive occurrences of a phrase within each selected passage.")]),
            Command("compare preview", "Review the exact synthesis message, destination and digest without calling a model.", .read, fields),
            Command("compare send", "Send reviewed passages to one saved connection. Records one separate run and may incur charges.", .model,
                    fields + [Field("digest", "Digest from compare preview with the same choices.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    /// Expose navigable sources and only the requested text, never the
    /// private fingerprints used by review and replay protection.
    func comparisonData(_ receipt: AnswerComparison.Receipt, prompt: String?) throws -> Object {
        let passages = prompt.flatMap(receipt.passages)
        let sources = try receipt.references.map { ref -> Object in
            let original = try db.get(AgentRun.self, id: ref.runID)
            var row: Object = ["label": ref.label, "runID": ref.runID.uuidString,
                               "link": DaymarkLink.record(.run, ref.runID).address,
                               "start": ref.start, "count": ref.count,
                               "state": original.map { ref.matches($0) ? "current" : "changed" } ?? "missing"]
            if let text = passages?[ref.label] { row["text"] = text }
            return row
        }
        return ["goal": receipt.goal.rawValue, "references": sources]
    }

    func comparison(_ action: String, _ p: Parameters) async throws -> Object {
        let selections = try p.list("answers").map { raw -> AnswerComparison.Selection in
            let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
            let invalid = DaymarkError("Use a run UUID or UUID:start:count for each answer.")
            guard let first = parts.first, let id = UUID(uuidString: String(first)) else { throw invalid }
            if parts.count == 1 { return .init(id) }
            guard parts.count == 3, let start = Int(parts[1]), let count = Int(parts[2]) else { throw invalid }
            return .init(id, start: start, count: count)
        }
        let report = try AnswerComparison.inspect(selections, in: db)
        let answers = try report.answers.map { answer -> Object in
            let run = answer.run
            var row: Object = ["label": answer.reference.label, "id": run.id.uuidString,
                    "link": DaymarkLink.record(.run, run.id).address, "worker": run.teamMemberName ?? run.agent,
                    "provider": run.provider.rawValue, "model": run.model, "role": run.role.rawValue,
                    "start": answer.reference.start, "count": answer.reference.count, "length": run.output.count,
                    "text": answer.text, "usage": try Wire.object(run.usage)]
            if p.has("find") { row["matchCount"] = answer.matches(p.string("find")).count }
            return row
        }
        let totals = report.usage
        var coverage: Object = ["answers": totals.runs, "metered": totals.metered, "priced": totals.priced]
        if totals.metered > 0 { coverage["totalTokens"] = totals.totalTokens }
        if totals.priced > 0 { coverage["estimatedCostUSD"] = totals.estimatedCostUSD }
        var result: Object = ["answers": answers, "usage": coverage]
        if action == "compare show" { return result }
        let preview = try AnswerComparison.preview(report, profile: p.id("profile"),
                                                   goal: .init(rawValue: p.string("goal")) ?? .brief,
                                                   focus: p.string("focus"), in: db)
        if action == "compare preview" {
            let profile = preview.profile
            result["message"] = preview.message
            result["digest"] = preview.digest
            result["connection"] = profile.name
            result["provider"] = profile.provider.rawValue
            result["model"] = profile.modelLabel
            result["destination"] = profile.provider.isCLI ? profile.destination : profile.endpoint
            return result
        }
        guard action == "compare send" else { throw DaymarkError("Unknown comparison action.") }
        let pending = try AnswerComparison.prepare(preview, digest: p.string("digest"), in: db)
        let run = try await AgentService(database: db).execute(pending.id)
        guard run.status == .completed else {
            throw DaymarkError("Synthesis \(run.id.uuidString) \(run.status.rawValue). \(run.summary)")
        }
        return ["run": try agentData(run, full: true), "link": DaymarkLink.record(.run, run.id).address]
    }
}
