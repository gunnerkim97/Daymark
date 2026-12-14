import Foundation

/// Plain text and answers use the same narrow, offline grammar. No general
/// quick-capture parsing is performed on generated content.
public enum ProjectPlanOutline {
    public static let byteLimit = 65_536
    private static let prefix = "Project goal\n"

    public static func request(for goal: String) throws -> AgentRequest {
        let name = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ProjectPlan.valid(name), name.count <= 150 else {
            throw DaymarkError("Describe your goal in a single line of up to 150 characters.")
        }
        let instructions = """
        Prepare an editable project plan in the same language as the goal.
        Return 3 to 12 short, distinct tasks in dependency order, one per line beginning with "- ".
        End each title with a whole-minute estimate like [30m]. Add a final [after 1,2] only when it depends on those earlier row numbers.
        For example, if the first task gathers photographs, a later line could read "- Edit the photographs [45m] [after 1]".
        Give independent tasks no dependency. Use no dates, headings, tools, commentary, or executable commands.
        """
        return AgentRequest(prompt: prefix + name + "\n\n" + instructions, role: .planner)
    }

    public struct Seed: Equatable, Sendable {
        public let name: String
        public let outline: String
        public let message: String?
    }

    /// Keep whole lines. If an answer has obvious list structure, filter out
    /// surrounding prose. Always disclose omission and show the edited text.
    public static func seed(from run: AgentRun) -> Seed {
        let goal = run.prompt.hasPrefix(prefix)
            ? String(run.prompt.dropFirst(prefix.count).prefix(while: { !$0.isNewline }))
            : run.title
        let name = String(goal.prefix(150))
        guard run.status == .completed, !run.output.isEmpty else {
            return Seed(name: name, outline: "", message: "A completed answer is required to start from a run.")
        }
        guard run.output.utf8.count <= byteLimit else {
            return Seed(name: name, outline: "", message: "This answer is long. Paste only the task lines you want to keep.")
        }
        let lines = run.output.split(whereSeparator: \.isNewline).map { String($0).agentTrimmed }.filter { !$0.isEmpty }
        let actions = lines.filter { $0.range(of: marker, options: .regularExpression) != nil }
        let chosen = actions.isEmpty ? lines : actions
        let message: String?
        if chosen.count > ProjectPlan.limit {
            message = "Only the first \(ProjectPlan.limit) lines are shown. Edit this list before continuing."
        } else if actions.isEmpty {
            message = "No list detected. Keep just the task lines you want."
        } else if chosen.count < lines.count {
            message = "Only list items from this answer are shown."
        } else { message = nil }
        return Seed(name: name, outline: chosen.prefix(ProjectPlan.limit).joined(separator: "\n"), message: message)
    }

    private static let marker = #"^(?:[-*+•]|[0-9]{1,4}[.)])\s+"#
    private static let duration = #"(?i)\s*\[\s*([0-9]{1,6})\s*(?:m|min|mins|분)\s*\]$"#
    private static let dependency = #"(?i)\s*\[\s*after\s+([^\[\]]+)\]$"#

    public static func read(_ outline: String, name: String, literal: Bool = false) throws -> ProjectPlan {
        guard outline.utf8.count <= byteLimit else { throw DaymarkError("Keep the outline under 64 KB.") }
        let lines = outline.split(whereSeparator: \.isNewline).map { String($0).agentTrimmed }.filter { !$0.isEmpty }
        guard (1...ProjectPlan.limit).contains(lines.count) else { throw DaymarkError("Enter 1 to \(ProjectPlan.limit) task lines.") }
        var tasks = [ProjectPlan.Task]()
        for (i, raw) in lines.enumerated() {
            guard raw.utf8.count <= 4_096 else { throw DaymarkError("Shorten task \(i + 1).") }
            var value = raw.replacingOccurrences(of: marker, with: "", options: .regularExpression).agentTrimmed
            if value.hasPrefix("[ ] ") { value = String(value.dropFirst(4)).agentTrimmed }
            if value.lowercased().hasPrefix("[x] ") {
                throw DaymarkError("Task \(i + 1) is checked off. Remove that line or clear the checkmark to create an open task.")
            }
            var after = Set<UUID>()
            var minutes = 30
            if !literal {
                if let text = take(dependency, from: &value) {
                    for token in text.split(separator: ",", omittingEmptySubsequences: false) {
                        guard let n = Int(String(token).agentTrimmed), n > 0, n <= i,
                              after.insert(tasks[n - 1].id).inserted else {
                            throw DaymarkError("Task \(i + 1) can only wait for earlier task numbers. List each number once.")
                        }
                    }
                }
                if let text = take(duration, from: &value), let amount = Int(text) {
                    guard (1...1440).contains(amount) else { throw DaymarkError("Use 1 to 1,440 minutes for task \(i + 1).") }
                    minutes = amount
                }
                if value.range(of: #"(?i)\[\s*after\b|\[\s*[+-]?[0-9]+\s*(?:m(?:in(?:s|utes?)?)?|분)\s*\]?$"#,
                               options: .regularExpression) != nil {
                    throw DaymarkError("Check task \(i + 1). Put the estimate before its links, or keep bracketed text as written.")
                }
            }
            guard ProjectPlan.valid(value), value.count <= 300 else {
                throw DaymarkError("Give task \(i + 1) a title of up to 300 characters.")
            }
            tasks.append(.init(value, minutes: minutes, after: after))
        }
        return ProjectPlan(name: name, tasks: tasks)
    }

    private static func take(_ pattern: String, from value: inout String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let all = Range(match.range, in: value), let capture = Range(match.range(at: 1), in: value) else { return nil }
        let token = String(value[capture]).agentTrimmed
        value.removeSubrange(all)
        value = value.agentTrimmed
        return token
    }
}
