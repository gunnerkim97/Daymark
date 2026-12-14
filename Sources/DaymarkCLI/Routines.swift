import DaymarkCore
import Foundation

/// Read-only projection of desktop module state. The background service never
/// changes preferences or runs model jobs, even if a profile is configured.
private struct ModuleState: Record {
    static let kind = "preferences"
    var id: UUID
    var disabled: Set<String>
}

extension Command {
    static var routines: [Command] {
        [
            Command("routine tick", "Check due non-model schedules once. Honors the Routines module switch.", .cliOnly, []),
            Command("routine list", "Show saved schedules, current state and next run times.", .read, Field.paging),
            Command("routine history", "List routine outcomes and resulting note or agent run IDs.", .read,
                    [Field("id", "Filter by routine UUID.")] + Field.paging),
            Command("routine add", "Save a new scheduled workflow.", .cliOnly, [
                .title, Field("action", "Type of work.", required: true, options: RoutineAction.allCases.map(\.rawValue)),
                Field("daily", "Run daily at HH:mm."), Field("weekdays", "Run on weekdays at HH:mm."),
                Field("interval", "Frequency in minutes.", .integer, bounds: 1...43200),
                Field("cron", "Five-field cron expression."), Field("zone", "Time zone ID, e.g. Asia/Seoul."),
                Field("source", "Public HTTPS feed URL or GitHub username."),
                Field("enabled", "Schedule future runs. Defaults to true.", .boolean),
                Field("profile", "Saved profile UUID for an agent job."), Field("prompt", "Agent prompt."), .task
            ]),
            Command("routine run", "Run a saved workflow once. Agent prompts require --allow-models.", .cliOnly, [.id]),
            Command("routine enable", "Resume a schedule. Agent prompts require --allow-models.", .cliOnly, [.id]),
            Command("routine disable", "Pause future runs of a schedule.", .cliOnly, [.id])
        ]
    }
}

extension DaymarkAPI {
    private func routineData(_ routine: Routine) throws -> Object {
        var object = try Wire.object(routine)
        for name in ["knownEntries", "profileSignature", "prompt"] { object[name] = nil }
        object["scheduleLabel"] = routine.schedule.label
        return object
    }

    private func runData(_ run: RoutineRun) throws -> Object {
        var object = try Wire.object(run)
        object["ownerProcessID"] = nil
        return object
    }

    func routine(_ name: String, _ p: Parameters) async throws -> Object {
        let service = RoutineService(database: db, agentsEnabled: allowModels)
        switch name {
        case "routine tick":
            guard try db.all(ModuleState.self).first?.disabled.contains("routines") != true else {
                return ["checked": false, "reason": "Routines disabled"]
            }
            await RoutineService(database: db, agentsEnabled: false, deferModelJobs: true).tick()
            return ["checked": true, "models": false]
        case "routine list": return try p.page(db.all(Routine.self)) { try routineData($0) }
        case "routine history":
            let id = try p.optionalID("id")
            let runs = try db.all(RoutineRun.self).filter { id == nil || $0.routineID == id }
            return try p.page(runs) { try runData($0) }
        case "routine add":
            guard let action = RoutineAction(rawValue: p.string("action")) else { throw DaymarkError("Unknown routine action.") }
            if action == .agent && !allowModels { throw DaymarkError("Agent schedules require --allow-models.") }
            let choices = ["daily", "weekdays", "interval", "cron"].filter(p.has)
            guard choices.count == 1 else {
                throw DaymarkError("Choose exactly one schedule using --daily, --weekdays, --interval or --cron.")
            }
            let schedule: RoutineSchedule
            switch choices[0] {
            case "daily": schedule = .daily(minute: try p.minute("daily"))
            case "weekdays": schedule = .weekdays(minute: try p.minute("weekdays"))
            case "interval": schedule = .interval(minutes: p.integer("interval"))
            default: schedule = .cron(p.string("cron"))
            }
            var value = Routine(title: p.string("title"), action: action, schedule: schedule)
            value.enabled = p.flag("enabled", true)
            value.timeZoneID = p.string("zone", TimeZone.current.identifier)
            value.source = p.string("source")
            value.prompt = p.string("prompt")
            value.taskID = try p.optionalID("task")
            value.profileID = try p.optionalID("profile")
            return try routineData(service.save(value))
        case "routine enable", "routine disable", "routine run":
            let id = try p.id()
            let existing = try fetch(Routine.self, id)
            guard existing.action != .agent || allowModels || name == "routine disable" else {
                throw DaymarkError("Running or enabling a model schedule requires --allow-models.")
            }
            if name != "routine run" {
                try service.setEnabled(name == "routine enable", id: id)
                return try routineData(fetch(Routine.self, id))
            }
            let run = try await service.run(id)
            if run.status == .failed { throw DaymarkError("Run \(run.id.uuidString) failed. \(run.summary)") }
            return try runData(run)
        default: throw DaymarkError("Unknown routine action.")
        }
    }
}
