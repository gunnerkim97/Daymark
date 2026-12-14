import DaymarkCore
import Foundation

extension Command {
    static var workerReports: [Command] {
        let fields = [
            Field("id", "Worker run UUID.", required: true),
            Field("profile", "Saved connection for this summary.", required: true),
            Field("goal", "Emphasis, usually outcome.", options: TeamSummary.allCases.map(\.rawValue)),
            Field("includeRequest", "Include up to 1,500 characters from this worker’s prompt. Off by default.", .boolean),
            Field("includeResult", "Include up to 3,000 characters from this worker’s output. Off by default.", .boolean)
        ]
        return [
            Command("worker list", "See each worker's own status and most recent summary separately.", .read,
                    [Field("task", "Linked task UUID."), Field("active", "Include only running, queued or blocked workers.", .boolean)] + Field.paging),
            Command("worker preview", "Read the exact status summary request, destination and review digest. No model call.", .read, fields),
            Command("worker summarize", "Send one worker’s reviewed updates to the selected model. May incur charges.", .model,
                    fields + [Field("digest", "Review digest from worker preview with the same options.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    func worker(_ action: String, _ p: Parameters) async throws -> Object {
        if action == "worker list" {
            let task = try p.optionalID("task")
            let records = try WorkerStatus.list(db.all(AgentRun.self), summaries: db.all(WorkerSummary.self))
            let selected = records.filter { value in
                (!p.flag("active") || !value.source.status.isTerminal) && (task == nil || value.source.taskID == task)
            }.sorted {
                if $0.source.updatedAt != $1.source.updatedAt { return $0.source.updatedAt > $1.source.updatedAt }
                return $0.source.id.uuidString < $1.source.id.uuidString
            }
            return try p.page(selected) { worker in
                var row: Object = ["source": try agentData(worker.source)]
                if let report = worker.report, let receipt = worker.receipt {
                    let current = worker.current
                    var summary: Object = ["run": report.id.uuidString, "goal": receipt.goal.rawValue,
                                           "current": current, "status": report.status.rawValue,
                                           "connection": report.agent, "usage": try Wire.object(report.usage)]
                    if current, let text = worker.text { summary["text"] = text }
                    row["summary"] = summary
                }
                return row
            }
        }
        let options = try WorkerSummary.Options(source: p.id(), profile: p.id("profile"),
                                                goal: TeamSummary(rawValue: p.string("goal")) ?? .outcome,
                                                includeRequest: p.flag("includeRequest"), includeResult: p.flag("includeResult"))
        if action == "worker preview" {
            let value = try WorkerSummary.preview(options, in: db)
            return ["message": value.review.message, "digest": value.digest, "updates": value.updateCount,
                    "connection": value.review.profile?.name ?? "", "destination": value.review.profile?.destination ?? "",
                    "model": value.review.profile?.model ?? ""]
        }
        let link = try WorkerSummary.prepare(options, digest: p.string("digest"), in: db)
        let run = try await AgentService(database: db).execute(link.agentRunID)
        guard run.status == .completed else {
            throw DaymarkError("Summary \(run.id.uuidString) \(run.status.rawValue). \(run.summary)")
        }
        return ["source": link.sourceID.uuidString, "run": try agentData(run, full: true)]
    }
}
