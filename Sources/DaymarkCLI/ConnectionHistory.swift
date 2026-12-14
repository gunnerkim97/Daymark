import Foundation
import DaymarkCore

extension Command {
    static var connectionHistory: [Command] {
        let query: [Field] = [
            .task,
            Field("period", "Creation days through today, in this Mac’s time zone. Default 30d.",
                  options: ConnectionReport.Period.allCases.map(\.rawValue)),
            Field("role", "Compare runs in one role.", options: AgentRole.allCases.map(\.rawValue)),
            Field("length", "Timing sample only. All replies, under 500 output tokens, 500–1,999 or 2,000 and over.",
                  options: ConnectionReport.Length.allCases.map(\.rawValue))
        ] + Field.paging
        let profile = Field("profile", "Connection UUID from connection history.", required: true)
        return [
            Command("connection history", "Read connection outcomes. Includes deleted profiles. Excludes external activity. No model calls.",
                    .read, query),
            Command("connection models", "Read median execution seconds and output coverage for completed runs by recorded model.",
                    .read, [profile] + query),
            Command("connection attempts", "Inspect run IDs and measurements in one connection, without text or endpoints.", .read, [
                profile, Field("filter", "Attempt subset. Timed uses the selected length sample.",
                               options: ConnectionReport.Filter.allCases.map(\.rawValue)),
                Field("model", "Exact recorded model ID. Use an empty string to match missing IDs.")
            ] + query)
        ]
    }
}

extension DaymarkAPI {
    func connectionHistory(_ name: String, _ p: Parameters) throws -> Object {
        let period = ConnectionReport.Period(rawValue: p.string("period")) ?? .month
        let role = AgentRole(rawValue: p.string("role"))
        let length = ConnectionReport.Length(rawValue: p.string("length")) ?? .all
        let task = try p.optionalID("task")
        let (runs, profiles) = try db.transaction { try (db.all(AgentRun.self), db.all(AgentProfile.self)) }
        let report = ConnectionReport(runs: runs, profiles: profiles, period: period, role: role,
                                      length: length, taskID: task)
        let iso = ISO8601DateFormatter()
        var output: Object
        if name == "connection history" {
            output = p.page(report.groups) { group in
                var summary: Object = [
                    "profile": group.id.uuidString, "name": group.name, "provider": group.provider.rawValue,
                    "saved": group.isSaved, "attempts": group.attempts.count, "completed": group.completed,
                    "failed": group.failed, "cancelled": group.cancelled, "active": group.active,
                    "resolved": group.resolved, "models": group.models.count, "sampled": group.sampled
                ]
                summary["completionRate"] = group.completionRate
                summary["latestFailureID"] = group.latestFailure?.id.uuidString
                summary["latestFailureAt"] = group.latestFailure?.finishedAt.map(iso.string)
                return summary
            }
        } else {
            let profile = try p.id("profile")
            let group = report.groups.first { $0.id == profile }
            if name == "connection models" {
                output = p.page(group?.models ?? []) { timing in
                    var row: Object = [
                        "model": timing.id, "completed": timing.completed, "timed": timing.timed,
                        "sampled": timing.sampled, "reportingOutput": timing.reportingOutput
                    ]
                    row["medianSeconds"] = timing.medianSeconds
                    row["medianOutputTokens"] = timing.medianOutputTokens
                    row["recentSampleID"] = timing.recentSampleID?.uuidString
                    return row
                }
            } else if name == "connection attempts" {
                let filter = ConnectionReport.Filter(rawValue: p.string("filter")) ?? .all
                let attempts = (group?.attempts ?? []).filter {
                    $0.matches(filter) && (!p.has("model") || p.string("model") == $0.model)
                }
                output = p.page(attempts) { attempt in
                    var row: Object = [
                        "id": attempt.id.uuidString, "model": attempt.model, "status": attempt.status.rawValue,
                        "role": attempt.role.rawValue, "createdAt": iso.string(from: attempt.createdAt),
                        "sampled": attempt.sampled
                    ]
                    row["finishedAt"] = attempt.finishedAt.map(iso.string)
                    row["seconds"] = attempt.seconds
                    row["outputTokens"] = attempt.outputTokens
                    return row
                }
                output["filter"] = filter.rawValue
            } else { throw DaymarkError("Unknown connection report.") }
            output["profile"] = profile.uuidString
        }
        output["period"] = period.rawValue
        output["role"] = role?.rawValue
        output["length"] = length.rawValue
        output["from"] = report.interval.map { iso.string(from: $0.lowerBound) }
        output["untilExclusive"] = report.interval.map { iso.string(from: $0.upperBound) }
        output["timeZone"] = TimeZone.current.identifier
        return output
    }
}
