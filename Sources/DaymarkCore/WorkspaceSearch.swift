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

    private struct Query: Sendable {
        let text: String
        let tokens: [WorkspaceSearchToken]
        let kinds: Set<Kind>
        let limit: Int

        init?(_ text: String, only kind: Kind?, limit: Int, excluding hidden: Set<Kind>) {
            self.limit = min(200, limit)
            self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.tokens = WorkspaceSearch.tokens(text).map(WorkspaceSearchToken.init)
            self.kinds = Set(kind.map { [$0] } ?? Kind.allCases).subtracting(hidden)
            guard limit > 0, !tokens.isEmpty, !kinds.isEmpty else { return nil }
        }
    }

    private struct Ranked: Sendable {
        let rank: Int
        let hit: Hit
    }

    private var size: Int {
        views.count + projects.count + tasks.count + questions.count + runs.count + routines.count + notes.count
    }

    public func matches(_ text: String, only kind: Kind? = nil, limit: Int = 35,
                        excluding hidden: Set<Kind> = []) -> [Hit] {
        guard let query = Query(text, only: kind, limit: limit, excluding: hidden) else { return [] }
        return scan(query, in: 0..<size, names: names(for: query)).map(\.hit)
    }

    /// For interactive searches, divide large snapshots into contiguous
    /// ranges. No worker can discard a match needed in the global top K.
    /// Merge in original range order so equal scores remain deterministic.
    public func matching(_ text: String, only kind: Kind? = nil, limit: Int = 35,
                         excluding hidden: Set<Kind> = []) async -> [Hit] {
        guard !Task.isCancelled, let query = Query(text, only: kind, limit: limit, excluding: hidden) else { return [] }
        let names = names(for: query)
        let workers = min(4, max(1, size / 3000))
        if workers == 1 { return scan(query, in: 0..<size, names: names).map(\.hit) }
        return await withTaskGroup(of: (Int, [Ranked]).self) { group in
            for i in 0..<workers {
                let range = (size * i / workers)..<(size * (i + 1) / workers)
                group.addTask { (i, self.scan(query, in: range, names: names)) }
            }
            var parts = Array(repeating: [Ranked](), count: workers)
            for await (index, hits) in group { parts[index] = hits }
            guard !Task.isCancelled else { return [] }
            return parts.flatMap { $0 }.sorted { $0.rank > $1.rank }.prefix(query.limit).map(\.hit)
        }
    }

    private func names(for query: Query) -> [UUID: String] {
        guard query.kinds.contains(.task), !tasks.isEmpty else { return [:] }
        return Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func scan(_ query: Query, in bounds: Range<Int>, names: [UUID: String]) -> [Ranked] {
        // The slices share the immutable source arrays. Projects and their
        // milestones always stay together, even at a partition boundary.
        var offset = 0
        func take<Element>(_ items: [Element]) -> ArraySlice<Element> {
            defer { offset += items.count }
            let range = (bounds.lowerBound - offset)..<(bounds.upperBound - offset)
            return items[range.clamped(to: items.indices)]
        }
        let views = take(self.views), projects = take(self.projects), tasks = take(self.tasks)
        let questions = take(self.questions), runs = take(self.runs)
        let routines = take(self.routines), notes = take(self.notes)
        let limit = query.limit
        var results = [Ranked]()
        results.reserveCapacity(limit + 1)

        func add(_ type: Kind, _ id: UUID, _ title: String, tags: [String] = [], fields: [String] = [],
                 hint: String? = nil, project: UUID? = nil, day: Date? = nil, done: Bool = false) {
            guard query.kinds.contains(type) else { return }
            var rank = 0
            var tag: String?
            var snippet: (String, Range<String.Index>)?
            for token in query.tokens {
                if token.tag {
                    let matching = tags.first { token.text.isEmpty || token.match($0) != nil }
                    guard let matching else { return }
                    tag = matching
                    rank += 50
                } else if let found = token.match(title) {
                    rank += found.lowerBound == title.startIndex ? 90 : 70
                } else if let matching = tags.first(where: { token.match($0) != nil }) {
                    tag = matching
                    rank += 45
                } else {
                    var found = false
                    for field in fields where !field.isEmpty {
                        if let range = token.match(field) {
                            if snippet == nil { snippet = (field, range) }
                            rank += 15
                            found = true
                            break
                        }
                    }
                    if !found { return }
                }
            }
            if title.compare(query.text, options: WorkspaceSearchToken.options) == .orderedSame { rank += 300 }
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
            results.insert(Ranked(rank: rank, hit: hit), at: position)
            if results.count > limit { results.removeLast() }
        }

        if query.kinds.contains(.view) {
            for view in views {
                if Task.isCancelled { return [] }
                add(.view, view.id, view.name)
            }
        }
        if query.kinds.contains(.project) || query.kinds.contains(.milestone) {
            for project in projects where !project.archived {
                if Task.isCancelled { return [] }
                add(.project, project.id, project.name, fields: [project.details])
                for point in project.milestones ?? [] {
                    add(.milestone, point.id, point.title, fields: [project.name], hint: project.name,
                        project: project.id, day: point.day, done: point.isDone)
                }
            }
        }
        if query.kinds.contains(.task) {
            for task in tasks {
                if Task.isCancelled { return [] }
                let name = task.projectID.flatMap { names[$0] }
                let fields = [name ?? ""] + task.steps.map(\.title) + [task.notes]
                add(.task, task.id, task.title, tags: task.tags, fields: fields, hint: name,
                    project: task.projectID, day: task.day, done: task.isDone)
            }
        }
        if query.kinds.contains(.question) {
            for question in questions {
                if Task.isCancelled { return [] }
                add(.question, question.id, question.title, fields: question.highlights.flatMap { [$0.quote, $0.comment] })
            }
        }
        if query.kinds.contains(.run) {
            for run in runs {
                if Task.isCancelled { return [] }
                add(.run, run.id, run.title, fields: [run.agent, run.model, run.summary], hint: run.agent,
                    done: run.status.isTerminal)
            }
        }
        if query.kinds.contains(.routine) {
            for routine in routines {
                if Task.isCancelled { return [] }
                add(.routine, routine.id, routine.title)
            }
        }
        if query.kinds.contains(.note) {
            for note in notes {
                if Task.isCancelled { return [] }
                add(.note, note.id, note.title, tags: note.tags, fields: [note.sourceURL ?? "", note.origin, note.body],
                    hint: note.sourceURL)
            }
        }
        return Task.isCancelled ? [] : results
    }

    public static func tokens(_ text: String) -> [String] {
        text.prefix(1024).split(whereSeparator: \.isWhitespace).prefix(16).map(String.init)
    }
}
