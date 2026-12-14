import SwiftUI
import DaymarkCore

/// The examples are disposable. These destinations are the only transitions
/// from an example into a person's workspace.
enum FieldGuideTopic: String, CaseIterable, Identifiable {
    case capture, planning, projects, focus, library, research, agents, routines, dashboard, recovery

    struct Step {
        let title: String
        let body: String
        init(_ title: String, _ body: String) {
            self.title = title
            self.body = body
        }
    }

    var id: String { rawValue }
    var module: ModuleID {
        switch self {
        case .capture: return .tasks
        case .planning: return .planner
        case .projects: return .projects
        case .focus: return .focus
        case .library: return .library
        case .research: return .research
        case .agents: return .agents
        case .routines: return .routines
        case .dashboard: return .dashboard
        case .recovery: return .settings
        }
    }

    var name: String {
        switch self {
        case .capture: return "Capture"
        case .recovery: return "Backups"
        default: return module.title
        }
    }

    var symbol: String { self == .recovery ? "externaldrive" : module.symbol }

    var title: String {
        switch self {
        case .capture: return "Capture a task"
        case .planning: return "Find a time that fits"
        case .projects: return "Protect a milestone"
        case .focus: return "Make time for one task"
        case .library: return "Connect two notes"
        case .research: return "Trace a claim to its source"
        case .agents: return "Choose a connection"
        case .routines: return "Schedule a morning plan"
        case .dashboard: return "Arrange your widgets"
        case .recovery: return "Keep a copy of your work"
        }
    }

    var steps: [Step] {
        switch self {
        case .capture: return [
            Step("Start with ⌘N", "Type a title, a day and a time. Add a duration like 45m or a tag like #print."),
            Step("Check the preview", "Press Return to add the task or ⌘Return to edit details. Use ⇧⌘L to paste a whole list.")
        ]
        case .planning: return [
            Step("Set your hours", "In Planner, open Plan and choose Working hours. Set the days you work and add breaks."),
            Step("Review before applying", "Deselect tasks to skip, then apply the plan. Press ⌘Z while the Undo notice is visible to reverse it.")
        ]
        case .projects: return [
            Step("Link work to a target", "Open a project, add a milestone and choose a task in that project. Set a target day."),
            Step("Review the At risk list", "Look for work planned too late. Moving the task keeps its deadline and the milestone date.")
        ]
        case .focus: return [
            Step("Choose a task or Open focus", "Set a length and press Start. Click the menu bar timer to pause, resume or finish."),
            Step("Look back in Review", "Select a day to see finished sessions and completed tasks. Write a reflection or move unfinished work.")
        ]
        case .library: return [
            Step("Add a link", "Open a note and choose New linked note. A saved link works even if you rename the other note."),
            Step("Follow the connection", "In Map, solid lines show links or references. Dashed lines suggest a shared tag or task. Use Paths to explore further.")
        ]
        case .research: return [
            Step("Collect a passage", "Start a question and choose Add source. Select text in a source and choose Highlight."),
            Step("Write an answer", "Choose Cite to insert a reference. Saving creates a Library note with a bibliography.")
        ]
        case .agents: return [
            Step("Check the destination", "Add a connection. In New run, attach just the task or notes you need. Read Preview request before sending."),
            Step("Follow each run", "Open a run for its progress and result. Usage shows recorded runs and the measurements each tool reports.")
        ]
        case .routines: return [
            Step("Choose New routine", "Select Morning plan and a time zone. Check the next run. The plan saves your day’s tasks in Library."),
            Step("Try it manually", "Turn off Run automatically and save. Press play to run once. Scheduled checks normally need Daymark running.")
        ]
        case .dashboard: return [
            Step("Choose what to show", "Use Choose widgets to move, resize or hide a card. Hiding a card keeps its module available."),
            Step("Keep a few arrangements", "Use the layouts menu to save your setup by name. Changing layouts leaves disabled modules off.")
        ]
        case .recovery: return [
            Step("Choose the right file", "In Data & tools, Save backup copies the full database. Use Workspace JSON to move your work to another Mac."),
            Step("Recover selected content", "Review the import before saving. Recovery skips settings, agents and routines. Keep your files private.")
        ]
        }
    }

    /// Include names people might search for even when the guide uses a shorter label.
    private var keywords: String {
        switch self {
        case .capture: return "quick add inbox project steps checklist triage paste priority repeat tags template duration"
        case .planning: return "calendar Apple busy availability find free block schedule exceptions weekly break lunch"
        case .projects: return "deadline dates target due tasks timeline slipping"
        case .focus: return "timer work break sessions carry forward reflection history review"
        case .library: return "memory wiki knowledge graph backlinks tags suggestions search references map paths"
        case .research: return "reading sources web article notes PDF paper quotes evidence citation bibliography"
        case .agents:
            let providers = AgentProviderGroup.allCases.flatMap(\.providers)
            let names = providers.map(\.label).joined(separator: " ")
            let presets = AgentProvider.geminiCLI.suggestedModels.joined(separator: " ")
            return "local servers CLI cloud coding tools usage costs tokens provider models \(names) \(presets)"
        case .routines: return "automatic feed news RSS GitHub stars cron weekday wrap up schedule recurring digest"
        case .dashboard: return "widgets card edit layout grid arrange resize modules hide settings navigation"
        case .recovery: return "export import JSON CSV SQLite backup restore portability missing data"
        }
    }

    static func matches(_ text: String) -> [Self] {
        let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if terms.isEmpty { return allCases }
        return allCases.filter { topic in
            let words = [topic.name, topic.title, topic.module.title, topic.keywords] +
                topic.steps.flatMap { [$0.title, $0.body] }
            let haystack = words.joined(separator: " ")
            return terms.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
        }
    }

    var openTitle: String {
        switch self {
        case .agents: return "Open Connections"
        case .recovery: return "Open Data & tools"
        default: return "Open \(module.title)"
        }
    }

    @MainActor func open(in model: Workspace) {
        guard model.enabled(module) else {
            model.go(.settings, section: .modules)
            return
        }
        switch self {
        case .agents: model.go(.agents, section: .connections)
        case .recovery: model.go(.settings, section: .dataTools)
        default: model.go(module)
        }
    }
}
