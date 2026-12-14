import Foundation

/// A bounded search across visible work. Never indexes API credentials,
/// model prompts, full agent outputs or calendar events.
public struct WorkspaceSearch: Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case task, project, milestone, note, question, run, routine, view
    }
    public struct Hit: Identifiable, Codable, Equatable, Sendable {
        public let kind: Kind
        public let id: UUID
        public let title: String
        public let detail: String?
        public let tag: String?
        public let projectID: UUID?
        @CivilDay public private(set) var day: Date?
        public let done: Bool
    }

    public let tasks: [WorkItem]
    public let notes: [Note]
    public let projects: [Project]
    public let questions: [ResearchQuestion]
    public let routines: [Routine]
    public let runs: [AgentRun]
    public let views: [TaskViewRule]
    public init(tasks: [WorkItem] = [], notes: [Note] = [], projects: [Project] = [],
                questions: [ResearchQuestion] = [], routines: [Routine] = [],
                runs: [AgentRun] = [], views: [TaskViewRule] = []) {
        self.tasks = tasks
        self.notes = notes
        self.projects = projects
        self.questions = questions
        self.routines = routines
        self.runs = runs
        self.views = views
    }

    public func matches(_ text: String, only kind: Kind? = nil, limit: Int = 35) -> [Hit] {
        let limit = min(200, max(0, limit))
        let words = Self.tokens(text)
        guard limit > 0, !words.isEmpty else { return [] }
        var results: [(rank: Int, hit: Hit)] = []
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.name) })

        func add(_ type: Kind, _ id: UUID, _ title: String, tags: [String] = [], fields: [String] = [],
                 hint: String? = nil, project: UUID? = nil, day: Date? = nil, done: Bool = false) {
            if let kind, kind != type { return }
            var rank = 0
            var tag: String?
            var snippet: (String, Range<String.Index>)?
            for token in words {
                if token.first == "#" {
                    let prefix = String(token.dropFirst())
                    let matching = tags.first { prefix.isEmpty || $0.range(of: prefix, options: options.union(.anchored)) != nil }
                    guard let matching else { return }
                    tag = matching
                    rank += 50
                } else if let found = title.range(of: token, options: options) {
                    rank += found.lowerBound == title.startIndex ? 90 : 70
                } else if let matching = tags.first(where: { $0.range(of: token, options: options) != nil }) {
                    tag = matching
                    rank += 45
                } else {
                    var found = false
                    for field in fields where !field.isEmpty {
                        if let range = field.range(of: token, options: options) {
                            if snippet == nil { snippet = (field, range) }
                            rank += 15
                            found = true
                            break
                        }
                    }
                    if !found { return }
                }
            }
            if title.compare(query, options: options) == .orderedSame { rank += 300 }
            if !done { rank += 1 }
            // Retain source order within equal scores. Avoid formatting a
            // snippet that cannot reach the visible list.
            if results.count == limit && rank <= results.last!.rank { return }
            let detail: String?
            if let (field, match) = snippet {
                let start = field.index(match.lowerBound, offsetBy: -36, limitedBy: field.startIndex) ?? field.startIndex
                let value = field[start...].prefix(120).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                detail = (start == field.startIndex ? "" : "…") + value
            } else { detail = hint.map { String($0.prefix(120)) } }
            let hit = Hit(kind: type, id: id, title: String(title.prefix(240)), detail: detail,
                          tag: tag.map { String($0.prefix(70)) }, projectID: project, day: CivilDay(wrappedValue: day), done: done)
            let position = results.firstIndex { $0.rank < rank } ?? results.endIndex
            results.insert((rank, hit), at: position)
            if results.count > limit { results.removeLast() }
        }

        if kind == nil || kind == .view {
            for view in views { add(.view, view.id, view.name) }
        }
        if kind == nil || kind == .project || kind == .milestone {
            for project in projects where !project.archived {
                if Task.isCancelled { return [] }
                add(.project, project.id, project.name, fields: [project.details])
                for point in project.milestones ?? [] {
                    add(.milestone, point.id, point.title, fields: [project.name], hint: project.name,
                        project: project.id, day: point.day, done: point.isDone)
                }
            }
        }
        if kind == nil || kind == .task {
            for task in tasks {
                if Task.isCancelled { return [] }
                let name = task.projectID.flatMap { names[$0] }
                let fields = [name ?? ""] + task.steps.map(\.title) + [task.notes]
                add(.task, task.id, task.title, tags: task.tags, fields: fields, hint: name,
                    project: task.projectID, day: task.day, done: task.isDone)
            }
        }
        if kind == nil || kind == .question {
            for question in questions {
                if Task.isCancelled { return [] }
                add(.question, question.id, question.title, fields: question.highlights.flatMap { [$0.quote, $0.comment] })
            }
        }
        if kind == nil || kind == .run {
            for run in runs {
                if Task.isCancelled { return [] }
                add(.run, run.id, run.title, fields: [run.agent, run.model, run.summary], hint: run.agent,
                    done: run.status.isTerminal)
            }
        }
        if kind == nil || kind == .routine {
            for routine in routines { add(.routine, routine.id, routine.title) }
        }
        if kind == nil || kind == .note {
            for note in notes {
                if Task.isCancelled { return [] }
                add(.note, note.id, note.title, tags: note.tags, fields: [note.sourceURL ?? "", note.origin, note.body],
                    hint: note.sourceURL)
            }
        }
        return results.map(\.hit)
    }

    public static func tokens(_ text: String) -> [String] {
        text.prefix(1024).split(whereSeparator: \.isWhitespace).prefix(16).map(String.init)
    }
}
