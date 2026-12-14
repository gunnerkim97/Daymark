import Foundation
import DaymarkCore

extension Command {
    static var projectPlans: [Command] {
        let fields: [Field] = [
            Field("name", "New project name, up to 150 characters.", required: true),
            Field("text", "1 to 24 task lines. A line like 'Send the proof [20m] [after 1,2]' waits on tasks 1 and 2. Omit to use a completed run."),
            Field("run", "Completed source run UUID. Does not invoke a model."),
            Field("linkSource", "Keep the run UUID on the project. Defaults to false.", .boolean),
            Field("literal", "Keep bracketed text literally and use 30-minute estimates.", .boolean),
            Field("milestones", "Mark listed tasks as checkpoints. Each entry is TASK_NUMBER=YYYY-MM-DD. Does not schedule the tasks.", .array),
            Field("color", "Project color.", options: ProjectPlan.colors)
        ]
        return [
            Command("outline preview", "Review a project with ordered task links, estimates and optional milestone targets. No writes or model calls.", .read, fields),
            Command("outline apply", "Create a project and its tasks from the exact reviewed outline.", .write,
                    fields + [Field("digest", "Digest from outline preview.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    private struct OutlineSelection: Encodable {
        let review: ProjectPlan.Review
        let sourceFingerprint: String?
    }

    func projectPlan(_ name: String, _ p: Parameters) throws -> Object {
        let source = try p.optionalID("run").map { try fetch(AgentRun.self, $0) }
        let outline: String
        var extraction: String?
        if p.has("text") {
            outline = p.string("text")
        } else if let source {
            let seed = ProjectPlanOutline.seed(from: source)
            outline = seed.outline
            extraction = seed.message
            if outline.isEmpty { throw DaymarkError(extraction ?? "Paste the desired task lines using text.") }
        } else {
            throw DaymarkError("Provide task lines in text or choose a completed run.")
        }

        var draft = try ProjectPlanOutline.read(outline, name: p.string("name"), literal: p.flag("literal"))
        if let source { try draft.attach(source) }
        draft.linkSource = p.flag("linkSource")
        draft.color = p.string("color", "blue")
        let calendar = Calendar(identifier: .gregorian)
        for item in p.list("milestones") {
            let pair = item.components(separatedBy: "=")
            guard pair.count == 2, let number = Int(pair[0]), number > 0, number <= draft.tasks.count,
                  let day = TaskCapture.date(pair[1], calendar: calendar),
                  AgentUsageReport.dayKey(day, calendar: calendar) == pair[1],
                  draft.tasks[number - 1].milestone == nil else {
                throw DaymarkError("Give each milestone its own task number and date, for example 2=2027-03-15.")
            }
            draft.tasks[number - 1].milestone = day
        }
        let service = ProjectPlanService(database: db)
        let preview = try service.preview(draft)
        let review = preview.review
        let digest = try Wire.digest(OutlineSelection(review: review, sourceFingerprint: preview.source?.fingerprint))
        var result = try Wire.object(review)
        result["totalMinutes"] = review.totalMinutes
        result["readyCount"] = review.readyCount
        result["milestoneCount"] = review.milestoneCount
        result["linkCount"] = review.linkCount
        result["extraction"] = extraction
        if name == "outline preview" {
            result["digest"] = digest
        } else {
            guard digest == p.string("digest") else {
                throw DaymarkError("The plan changed. Review the new outline before creating it.")
            }
            let receipt = try service.apply(preview)
            result["project"] = try projectData(receipt.project)
            result["tasks"] = try receipt.tasks.map { try taskData($0) }
        }
        return result
    }
}
