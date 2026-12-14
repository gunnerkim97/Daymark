import DaymarkCore
import Foundation

extension Command {
    static var batch: [Command] {
        let inputs = [
            Field("text", "Plain lines or a Markdown checklist. Indent steps under a task.", required: true),
            Field("project", "Default project UUID."),
            Field("shortcuts", "Read English and Korean dates, times, deadlines, repeats, durations, priorities, projects and tags. Defaults to true.", .boolean),
            Field("lines", "Explicit source line numbers as strings. Includes checked or duplicate lines as open tasks when selected.", .array)
        ]
        return [
            Command("batch preview", "Review a task list without saving. Review every page and keep the digest.", .read, inputs + Field.paging),
            Command("batch apply", "Add reviewed tasks together. Repeat the exact preview arguments and digest.", .write,
                    inputs + [Field("digest", "Digest returned by batch preview.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    private struct Selection: Encodable {
        let rows: [BatchRow]
        let lines: [Int]
    }

    func batch(_ name: String, _ p: Parameters) throws -> Object {
        let service = BatchCapture(database: db)
        let plan = try service.preview(p.string("text"), projectID: p.optionalID("project"), shortcuts: p.flag("shortcuts", true))
        let lines: Set<Int>
        if p.has("lines") {
            let checked = try p.list("lines").map { value -> Int in
                guard let line = Int(value), line > 0 else { throw DaymarkError("Use positive line numbers.") }
                return line
            }
            lines = Set(checked)
            guard checked.count == lines.count, lines.isSubset(of: Set(plan.rows.map(\.line))) else {
                throw DaymarkError("Select each task line once. Skip blank lines and indented steps.")
            }
        } else {
            lines = Set(plan.rows.filter(\.selected).map(\.line))
        }
        let digest = try Wire.digest(Selection(rows: plan.rows, lines: lines.sorted()))
        if name == "batch preview" {
            var result = try p.page(plan.rows) { row in
                var output = try Wire.object(row)
                output["selected"] = lines.contains(row.line)
                return output
            }
            result["selected"] = lines.count
            result["digest"] = digest
            result["ready"] = !lines.isEmpty && !plan.rows.contains { lines.contains($0.line) && $0.problem != nil }
            return result
        }
        guard digest == p.string("digest") else { throw DaymarkError("The task list or selection changed. Preview it again.") }
        let saved = try service.apply(plan, lines: lines)
        let selected = plan.rows.filter { lines.contains($0.line) }
        let added: [Object] = zip(selected, saved.tasks).map { ["line": $0.0.line, "id": $0.1.id.uuidString] }
        return ["total": added.count, "items": added]
    }
}
