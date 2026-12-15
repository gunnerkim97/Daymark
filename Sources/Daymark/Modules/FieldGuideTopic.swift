import SwiftUI
import DaymarkCore

/// The examples are disposable. These destinations are the only transitions
/// from an example into a person's workspace.
enum FieldGuideTopic: String, CaseIterable, Identifiable {
    case capture, board, planning, briefing, forecast, habits, projects, focus, before, review
    case library, meetings, research, map, diary, memory, writing, figures
    case agents, playbooks, compare, trials, routines, reading, dashboard, recovery

    static let sections: [(name: String, topics: [FieldGuideTopic])] = [
        ("Plan", [.capture, .board, .planning, .briefing, .forecast, .habits, .projects]),
        ("Work", [.focus, .before, .review]),
        ("Explore", [.library, .meetings, .research, .map, .diary, .memory, .writing, .figures]),
        ("Delegate", [.agents, .playbooks, .compare, .trials]),
        ("Collect", [.routines, .reading]),
        ("Workspace", [.dashboard, .recovery])
    ]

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
        case .diary: return .diary
        case .memory: return .memory
        case .writing: return .writing
        case .figures: return .figures
        case .trials: return .trials
        case .capture, .board: return .tasks
        case .planning: return .planner
        case .briefing: return .briefing
        case .forecast: return .forecast
        case .habits: return .habits
        case .review: return .review
        case .map: return .workspaceMap
        case .projects: return .projects
        case .focus: return .focus
        case .before: return .before
        case .library, .meetings: return .library
        case .research: return .research
        case .agents, .playbooks, .compare: return .agents
        case .routines, .reading: return .routines
        case .dashboard: return .dashboard
        case .recovery: return .settings
        }
    }

    var name: String {
        switch self {
        case .figures: return "Figures"
        case .capture: return "Capture"
        case .board: return "Task board"
        case .meetings: return "Meetings"
        case .playbooks: return "Playbooks"
        case .compare: return "Compare"
        case .reading: return "Reading list"
        case .recovery: return "Backups"
        default: return module.title
        }
    }

    var symbol: String {
        switch self {
        case .recovery: return "externaldrive"
        case .board: return "rectangle.split.3x1"
        case .meetings: return "person.2"
        case .playbooks: return "text.book.closed"
        case .compare: return "square.split.2x1"
        case .reading: return "book"
        default: return module.symbol
        }
    }

    var title: String {
        switch self {
        case .diary: return "Start a diary entry"
        case .memory: return "Decide what a worker may recall"
        case .writing: return "Compare a change in a draft"
        case .figures: return "Check a translated quantity"
        case .trials: return "Compare answers without names"
        case .capture: return "Capture a task"
        case .board: return "Move work through the board"
        case .meetings: return "Prepare a meeting"
        case .playbooks: return "Reuse a prompt"
        case .compare: return "Compare agent answers"
        case .reading: return "Keep an article for later"
        case .planning: return "Find a time that fits"
        case .briefing: return "Choose what needs attention"
        case .forecast: return "Test a new commitment"
        case .habits: return "Build a reading habit"
        case .review: return "Look back at a day"
        case .map: return "Follow a connection"
        case .projects: return "Protect a milestone"
        case .before: return "Remember a check at the right time"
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
        case .diary: return [
            Step("Pick a moment", "In Diary, open Writing suggestions. Switch between completed work, plans and earlier events to find a starting point."),
            Step("Keep control of the text", "Use a local prompt or review the excerpts and model before asking for a suggestion. Edit the text you keep and press ⌘S.")
        ]
        case .memory: return [
            Step("Choose Try Memory", "Trace an exhibition’s glass requirement through two sources. Exclude the care note to see why the answer disappears."),
            Step("Review a suggestion", "Choose Later, Confirm or Reject. Check the next briefing. The exercise runs locally without enabling Memory for your own sources.")
        ]
        case .writing: return [
            Step("Start a section", "Choose New manuscript. Write a paragraph and mark it ready. A change returns the section to draft."),
            Step("Check the exact change", "Open a saved version to compare it with your current draft. Check what would change before restoring a version.")
        ]
        case .figures: return [
            Step("Paste both passages", "In Bilingual figures, enter the original and the translation. Check how each quantity was read in its own sentence."),
            Step("Verify the pairing", "Matching amounts can refer to different things. Separate a wrong pair or match the intended occurrences before marking a row checked.")
        ]
        case .trials: return [
            Step("Set the checks first", "Create a trial with two approaches, a question and two answers. Mark any essential checks Required before you freeze it."),
            Step("Grade before revealing", "A missed required check can outweigh more points. Score each case or abstain, then reveal the results to see which approach won.")
        ]
        case .capture: return [
            Step("Start with ⌘N", "Type a title, a day and a time. Add a duration like 45m or a tag like #print."),
            Step("Check the preview", "Press Return to add the task or ⌘Return to edit details. Use ⇧⌘L to paste a whole list.")
        ]
        case .board: return [
            Step("Open Board in Tasks", "Use the board button or search for Task board with ⌘K. Choose a project or a saved view to narrow the work."),
            Step("Move one card", "Drag it or use its Move to menu. Progress keeps the scheduled day. Schedule changes when the task is planned.")
        ]
        case .meetings: return [
            Step("Start with ⇧⌘M", "Choose Prepare agenda. Enter a question, set a length and select any work or reading to discuss."),
            Step("Review the agenda", "Choose Use agenda to edit the draft. Save the meeting to Library. Review tasks separately to create follow-ups.")
        ]
        case .playbooks: return [
            Step("Choose a starter", "In New run, open Playbooks. Fill in the inputs and check each highlighted value in the preview."),
            Step("Check the draft", "Use in draft prepares editable text. Check the connection, attached material and full request before choosing Run.")
        ]
        case .compare: return [
            Step("Open Status in Agents", "Choose Compare for two or more completed answers to one task. Select passages to read side by side."),
            Step("Find a phrase with ⌘F", "Highlights show matching words. Comparing is local. Synthesize asks you to review a separate model request.")
        ]
        case .reading: return [
            Step("Collect a digest", "Set up a feed or GitHub stars in Routines. The Reading tab lists the articles and repositories in saved digests."),
            Step("Choose what to keep", "Save to Library stores an excerpt and link. Mark read changes just this occurrence. You can also draft a task.")
        ]
        case .briefing: return [
            Step("Set up the day", "Choose Edit and write one intention. Pick up to three open tasks. Saving priorities leaves their schedules in place."),
            Step("Check Needs attention", "Mark an alert as reviewed for this day. The original task stays open. Find the alert again under Reviewed.")
        ]
        case .forecast: return [
            Step("Look ahead 7 or 14 days", "Open time accounts for bookings and suggested work. Check Needs review for tasks without a slot."),
            Step("Choose Try a task", "Set a length and deadline. Look for one continuous opening. Draft task lets you check the details before saving.")
        ]
        case .habits: return [
            Step("Set a goal", "Choose Check in for a manual count like pages. You can also count completed tasks with a tag or minutes of Focus."),
            Step("Try the plus button", "Reach ten pages, then select Yesterday. Each day has its own total. On the Habits page, choose any square to edit that day.")
        ]
        case .review: return [
            Step("Select a day in Last 7 days", "Completed tasks count on the day you checked them off. Unfinished work stays on its planned day."),
            Step("Decide what comes next", "Choose Reflect to write a highlight and next step. Carry forward lets you review which open tasks to move.")
        ]
        case .map: return [
            Step("Start with Find item", "Search for a project, task or note. Select a nearby card to explore its links. The back arrow retraces your steps."),
            Step("Find a route", "Choose Find route and select another item. The shortest path can pass through tasks, notes or projects.")
        ]
        case .planning: return [
            Step("Set your hours", "In Planner, open Plan and choose Working hours. Set the days you work and add breaks."),
            Step("Review before applying", "Deselect tasks to skip, then apply the plan. Press ⌘Z while the Undo notice is visible to reverse it.")
        ]
        case .projects: return [
            Step("Link work to a target", "Open a project, add a milestone and choose a task in that project. Set a target day."),
            Step("Review the At risk list", "Look for work planned too late. Moving the task keeps its deadline and the milestone date.")
        ]
        case .before: return [
            Step("Start on a task", "Control-click an open task and choose Before I start. Write a check or link a confirmed method or failed attempt in Memory."),
            Step("Review the matches", "Choose this task or an exact tag in the same project. Try the two tags above and see which one gets the check."),
            Step("Choose the right moment", "See a reminder in Focus or check it privately when preparing a request. It never changes your prompt.")
        ]
        case .focus: return [
            Step("Choose a task or Open focus", "Start the clock, then press ⇧⌘0 for Mini Focus. Pause or resume the timer above another app."),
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
            Step("Choose what to show", "Hold a widget title to arrange cards. Drag a card or use the arrow keys. Choose widgets changes which cards appear."),
            Step("Keep a few arrangements", "Use the layouts menu to save your setup by name. Changing layouts leaves disabled modules off.")
        ]
        case .recovery: return [
            Step("Choose the right file", "In Data & tools, Save backup copies the full database. Use Workspace JSON to move your work to another Mac."),
            Step("Recover selected content", "Review the import before saving. Recovery skips settings, agent runs and routines. Keep your files private.")
        ]
        }
    }

    /// Include names people might search for even when the guide uses a shorter label.
    private var keywords: String {
        switch self {
        case .diary: return "journal reflection past today planned writing suggestions private earlier"
        case .memory: return "knowledge graph memory session briefing context agent triples proposal embeddings private 기억"
        case .writing: return "manuscript words section writer edit proofreading diff versions"
        case .figures: return "Korean English translation figures quantities units conversion copies 만 번역 숫자"
        case .trials: return "evaluation model benchmarks prompts blind testing grader score quality cases"
        case .capture: return "quick add inbox project steps checklist triage paste priority repeat tags template duration"
        case .board: return "tasks kanban progress in progress hold stage move column lane done status drag"
        case .meetings: return "agenda preparation calendar notes actions decision question project follow-up"
        case .playbooks: return "agent reusable prompt templates inputs instructions role draft"
        case .compare: return "comparison synthesis worker team answers replies highlights results"
        case .reading: return "reading queue articles feeds saved unread read mark GitHub headlines"
        case .briefing: return "daily priorities intention alert reviewed needs attention"
        case .habits: return "check in streak goal rest skip daily pages progress ring"
        case .forecast: return "capacity workload deadline open time trial try a task longest slot"
        case .review: return "weekly day week finished completed carry forward reflect reflection last 7 days"
        case .map: return "workspace graph route links connections neighbors relationships find item"
        case .planning: return "calendar Apple busy availability find free block schedule exceptions weekly break lunch"
        case .projects: return "deadline dates target due tasks timeline slipping"
        case .before: return "personal checks lesson exact tag folded sample rules"
        case .focus: return "timer work break sessions carry forward reflection history review"
        case .library: return "wiki note backlinks tags suggestions search references map paths"
        case .research: return "reading sources web article notes PDF paper quotes evidence citation bibliography"
        case .agents:
            let providers = AgentProviderGroup.allCases.flatMap(\.providers)
            let names = providers.map(\.label).joined(separator: " ")
            let presets = AgentProvider.geminiCLI.suggestedModels.joined(separator: " ")
            return "local servers CLI cloud coding tools usage costs tokens provider models \(names) \(presets)"
        case .routines: return "automatic feed news RSS GitHub stars cron weekday wrap up schedule recurring digest"
        case .dashboard: return "widgets card edit layout grid jiggle drag arrange resize modules hide settings navigation"
        case .recovery: return "export import JSON CSV SQLite backup restore portability missing data"
        }
    }

    func hasName(_ text: String) -> Bool {
        name.localizedCaseInsensitiveCompare(text.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    static func matches(_ text: String) -> [Self] {
        let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if terms.isEmpty { return allCases }
        var results = allCases.filter { topic in
            let words = [topic.name, topic.title, topic.module.title, topic.keywords] +
                topic.steps.flatMap { [$0.title, $0.body] }
            let haystack = words.joined(separator: " ")
            return terms.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
        }
        // A direct search for “Map” or “Review” should lead to its own page
        // while still offering matches in the wording of other guides.
        if let index = results.firstIndex(where: { $0.hasName(text) }), index > 0 {
            let named = results.remove(at: index)
            results.insert(named, at: 0)
        }
        return results
    }

    var openTitle: String {
        switch self {
        case .agents: return "Open Connections"
        case .board: return "Open Board"
        case .meetings: return "New meeting"
        case .playbooks: return "Open Playbooks"
        case .compare: return "Open Status"
        case .reading: return "Open Reading"
        case .recovery: return "Open Data & tools"
        default: return "Open \(module.title)"
        }
    }

    @MainActor func unavailable(in model: Workspace) -> ModuleID? {
        if !model.enabled(module) { return module }
        if self == .before && !model.enabled(.tasks) { return .tasks }
        if self == .reading && !model.enabled(.library) { return .library }
        return nil
    }

    @MainActor func open(in model: Workspace) {
        guard unavailable(in: model) == nil else {
            model.go(.settings, section: .modules)
            return
        }
        switch self {
        case .agents: model.go(.agents, section: .connections)
        case .board: model.go(.tasks, section: .progressBoard)
        case .meetings: model.modal = .meeting(MeetingDraft())
        case .playbooks: model.modal = .playbooks(nil)
        case .compare: model.go(.agents, section: .workerStatus)
        case .reading: model.go(.routines, section: .readingQueue)
        case .recovery: model.go(.settings, section: .dataTools)
        default: model.go(module)
        }
    }
}
