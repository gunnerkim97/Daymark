import Foundation
import SQLite3

struct BeforeSwitches: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
    var memory: Bool { !disabled.contains("memory") }

    func requireProject(_ id: UUID?, database: Database) throws {
        guard let id else { return }
        guard !disabled.contains("projects"), try database.get(Project.self, id: id)?.archived == false else {
            throw DaymarkError("Choose an active project and enable Projects to use this task.")
        }
    }
}

struct BeforeTarget: Sendable {
    let task: WorkItem
    let sequence: Int64
    let rules: [UUID]
    let today: Bool
    let sensitive: Bool
}

struct BeforeSnapshot: Sendable {
    let rules: [BeforeRule]
    let projects: [UUID: Project]
    let problems: [UUID: String]
    let targets: [BeforeTarget]
    let attempts: [BeforeMoment: [UUID: String]]
    let version: Int64
    let stamps: [String: MemoryStamp]

    var linked: [BeforeRule] {
        rules.filter { $0.fromMemory && !$0.retired && problems[$0.id] == nil }
    }

    func board(_ memory: BeforeAuthorization, now: Date, calendar: Calendar) -> BeforeBoard {
        var byRule = [UUID: [BeforeMatch]]()
        var jobs = [BeforeBoard.Job]()
        let ready = rules.filter { problems[$0.id] == nil && !$0.retired }
        let lookup = Dictionary(uniqueKeysWithValues: ready.map { ($0.id, $0) })
        let marks = lookup.mapValues { rule in
            Dictionary(rule.marks.map { ($0.taskID, $0) }, uniquingKeysWith: { _, newest in newest })
        }
        for target in targets {
            let task = target.task
            let project = task.projectID.flatMap { projects[$0]?.name }
            var matches = [BeforeMatch]()
            for ruleID in target.rules {
                guard let rule = lookup[ruleID] else { continue }
                let passage = memory.passage(for: rule)
                if rule.fromMemory && (passage == nil || !memory.allowed.contains(task.id)) { continue }
                let mark = marks[ruleID]?[task.id]
                let attempt = attempts[rule.moment]?[task.id]
                let live = mark?.current(target.sequence, attempts: attempt, now: now, calendar: calendar) == true
                let row = BeforeMatch(rule: rule, projectName: project, task: task, today: target.today,
                                      decision: live ? mark?.decision : nil, passage: passage, sequence: target.sequence)
                byRule[ruleID, default: []].append(row)
                matches.append(row)
            }
            guard !matches.isEmpty else { continue }
            jobs.append(.init(task: task, today: target.today, projectName: project,
                              sensitive: target.sensitive, matches: matches))
        }
        let topics = rules.map { rule -> BeforeTopic in
            let project = rule.projectID.flatMap { projects[$0]?.name }
            let passage = memory.passage(for: rule)
            var issue = problems[rule.id]
            if issue == nil && rule.fromMemory && !rule.retired, case .task = rule.condition,
               byRule[rule.id]?.isEmpty != false {
                issue = "The original task or source is unavailable. Review the link before using this check."
            }
            if issue == nil && rule.fromMemory && passage == nil && !rule.retired {
                issue = "The confirmed source is unavailable or changed. Review its current evidence before using it again."
            }
            return BeforeTopic(rule: rule, projectName: project, problem: issue,
                               passage: issue == nil ? passage : nil, matches: byRule[rule.id] ?? [])
        }
        return BeforeBoard(topics: topics, jobs: jobs, validUntil: memory.validUntil)
    }
}

extension BeforeService {
    func access() throws -> BeforeSwitches {
        let options = try database.all(BeforeSwitches.self, limit: 1).first ??
            BeforeSwitches(id: UUID(), disabled: [])
        guard options.disabled.isDisjoint(with: ["before", "tasks"]) else {
            throw DaymarkError("Enable Tasks and Before I start to review these checks.")
        }
        return options
    }

    static let inputKinds = [BeforeRule.kind, BeforeSwitches.kind, WorkItem.kind, Project.kind, MemoryPolicy.kind]

    /// Take the ordinary workspace snapshot first, before acquiring a Memory
    /// catalog. The memory service always obtains those locks in the other order.
    func snapshot(for task: UUID?, moment: BeforeMoment?, trial: BeforeRule? = nil,
                  tools: Bool = false, now: Date, calendar: Calendar) throws -> BeforeSnapshot {
        try database.memoryRead {
            let version = database.version
            let settings = try access()
            let shared = try trial.map { [$0] } ?? database.all(BeforeRule.self)
            let rules = shared.filter { rule in
                (moment == nil || moment == rule.moment)
                    && (!tools || rule.shareCounts && !rule.retired && !rule.fromMemory)
            }.sorted { a, b in
                if a.created != b.created { return a.created > b.created }
                return a.id.uuidString < b.id.uuidString
            }
            var problems = [UUID: String]()
            var projects = [UUID: Project]()
            for rule in rules {
                if settings.disabled.contains(rule.moment.module) {
                    problems[rule.id] = "Turn on \(rule.moment == .focus ? "Focus" : "Agents") to use this check."
                } else if rule.fromMemory && !settings.memory {
                    problems[rule.id] = "This check needs Memory."
                } else if rule.instruction.validated != rule.instruction {
                    problems[rule.id] = "Review the wording before using this check."
                } else if let id = rule.projectID, projects[id] == nil {
                    if settings.disabled.contains("projects") {
                        problems[rule.id] = "Turn on Projects to use this check."
                    } else if let project = try database.get(Project.self, id: id), !project.archived {
                        projects[id] = project
                    } else {
                        problems[rule.id] = "This project is unavailable."
                    }
                }
            }
            let visible = rules.filter { !($0.retired || problems[$0.id] != nil) }
            let matches = try targets(for: task, rules: visible, projectRecords: projects, now: now, calendar: calendar)
            var attempts = [BeforeMoment: [UUID: String]]()
            let matchesSet = Set(matches.map(\.task.id))
            for scene in BeforeMoment.allCases {
                let skipped = Set(visible.lazy.filter { $0.moment == scene }.flatMap(\.marks)
                    .filter { $0.decision == .skipped && calendar.isDate($0.when, inSameDayAs: now) }.map(\.taskID))
                let ids = matchesSet.intersection(skipped)
                if !ids.isEmpty { attempts[scene] = try attemptsByTask(ids, moment: scene) }
            }
            let stamps = try trial == nil ? [:] : database.memoryCounts(Self.inputKinds)
            return BeforeSnapshot(rules: rules, projects: projects, problems: problems,
                                  targets: matches, attempts: attempts, version: version, stamps: stamps)
        }
    }

    private static func privateTags(_ tags: [String]) -> Bool {
        !MemoryScreen.allowed(tags.map(BeforeCondition.normalize))
            || !tags.allSatisfy(MemoryScreen.allowed)
    }

    static func privateText(_ task: WorkItem, maskedTags: Bool? = nil) -> Bool {
        (maskedTags ?? privateTags(task.tags)) || !MemoryScreen.allowed(task.title) || !MemoryScreen.allowed(task.notes)
    }

    private struct BindingKey: Hashable {
        let project: UUID?
        let condition: BeforeCondition
    }

    /// A single sweep over open tasks. Only decode complete records for real
    /// matches. Focus and the agent composer query just their selected task.
    private func targets(for id: UUID?, rules: [BeforeRule], projectRecords: [UUID: Project], now: Date,
                         calendar: Calendar) throws -> [BeforeTarget] {
        guard !rules.isEmpty else { return [] }
        let sorted = Dictionary(uniqueKeysWithValues: rules.enumerated().map { ($0.element.id, $0.offset) })
        let lookup = Dictionary(grouping: rules, by: { BindingKey(project: $0.projectID, condition: $0.condition) })
        let projects = Set(rules.map(\.projectID))
        let tags = Set(rules.compactMap { rule -> String? in
            if case let .tag(tag) = rule.condition { return tag }
            return nil
        })
        let policy = try MemoryPolicy.current(database)
        let hiddenProjects = Set(projectRecords.compactMap { key, project in
            !MemoryScreen.allowed(project.name) || policy.exclusions.contains(.init(project)) ? key : nil
        })
        let singles = rules.compactMap { item -> UUID? in
            if case let .task(id) = item.condition { return id }
            return nil
        }
        let exact = singles.count == rules.count && singles.count <= 256 ? singles : []
        let keys = id.map { [$0] } ?? exact
        let scope = keys.isEmpty ? "" : " AND id IN (" + keys.map { _ in "?" }.joined(separator: ",") + ")"
        let sql = """
            SELECT id,seq,json_extract(json,'$.projectID'),json_extract(json,'$.tags'),json
            FROM records WHERE kind=?\(scope) AND json_extract(json,'$.completedAt') IS NULL
            """
        let params = [WorkItem.kind] + keys.map(\.uuidString)
        var matchingTags = [Data: Set<String>]()
        var maskedTags = [Data: Bool]()
        var normalized = [String: String]()
        func matching(_ bytes: Data, decoder: JSONDecoder) throws -> Set<String> {
            if let cached = matchingTags[bytes] { return cached }
            var result = Set<String>()
            let values = try decoder.decode([String].self, from: bytes)
            for raw in values {
                let key = normalized[raw] ?? BeforeCondition.normalize(raw)
                if normalized.count < 1024 && raw.utf8.count <= 256 { normalized[raw] = key }
                if tags.contains(key) { result.insert(key) }
            }
            // Never retain a task payload between queries. Repeated tag lists
            // are common in project imports, so bound this per-read cache.
            if matchingTags.count < 1024 && bytes.count < 1024 { matchingTags[bytes] = result }
            return result
        }
        var targets = [BeforeTarget]()
        let decoder = Database.decoder()
        try database.memoryQuery(sql, params) { row in
            let rawProject = memoryText(row, 2)
            let project = UUID(uuidString: rawProject)
            guard rawProject.isEmpty || project != nil, projects.contains(project),
                  let key = UUID(uuidString: memoryText(row)) else { return }
            var destinations = lookup[.init(project: project, condition: .task(key))] ?? []
            if project != nil { destinations += lookup[.init(project: project, condition: .project)] ?? [] }
            let rawTags = memoryData(row, 3)
            if !tags.isEmpty {
                for tag in try matching(rawTags, decoder: decoder) {
                    destinations += lookup[.init(project: project, condition: .tag(tag))] ?? []
                }
            }
            guard !destinations.isEmpty else { return }
            let work = try decoder.decode(WorkItem.self, from: memoryData(row, 4))
            let ruleIDs = destinations.filter { $0.matches(work) }.map(\.id)
                .sorted { sorted[$0, default: 0] < sorted[$1, default: 0] }
            guard key == work.id, !ruleIDs.isEmpty else { return }
            let today = work.belongs(to: now, calendar: calendar)
                || work.deadline.map { calendar.isDate($0, inSameDayAs: now) } == true
            let privateProject = project.map(hiddenProjects.contains) ?? false
            let masked = maskedTags[rawTags] ?? Self.privateTags(work.tags)
            if maskedTags.count < 1024 && rawTags.count < 1024 { maskedTags[rawTags] = masked }
            let privateTask = Self.privateText(work, maskedTags: masked) || policy.exclusions.contains(.init(work))
            targets.append(.init(task: work, sequence: sqlite3_column_int64(row, 1), rules: ruleIDs,
                                 today: today, sensitive: privateProject || privateTask))
        }
        return targets.sorted {
            if WorkItem.plannedOrder($0.task, $1.task) { return true }
            if WorkItem.plannedOrder($1.task, $0.task) { return false }
            return $0.task.id.uuidString < $1.task.id.uuidString
        }
    }

    /// A skip lasts until a new matching attempt starts or the civil day ends.
    /// Changes within the same run do not count. Separate private, diary,
    /// Memory and comparison requests, manual logs and breaks cannot consume it.
    func attemptsByTask(_ ids: Set<UUID>, moment: BeforeMoment) throws -> [UUID: String] {
        let filter = moment == .focus
            ? "coalesce(json_extract(json,'$.entered'),0)=0 AND coalesce(json_extract(json,'$.rest'),0)=0"
            : """
              coalesce(json_extract(json,'$.maskedDraft'),0)=0
              AND coalesce(json_extract(json,'$.diaryAssist'),0)=0
              AND coalesce(json_extract(json,'$.memoryExtraction'),0)=0
              AND coalesce(json_extract(json,'$.memoryAnswer'),0)=0
              AND json_extract(json,'$.comparison') IS NULL
              AND json_extract(json,'$.teamBatchID') IS NULL
              """
        let sql = """
            SELECT id,json_extract(json,'$.taskID') FROM records
            WHERE kind=? AND json_extract(json,'$.taskID') IS NOT NULL AND \(filter)
            """
        var attempts = [UUID: [String]]()
        try database.memoryQuery(sql, [moment == .focus ? FocusSession.kind : AgentRun.kind]) { row in
            if let id = UUID(uuidString: memoryText(row, 1)), ids.contains(id) {
                attempts[id, default: []].append(memoryText(row))
            }
        }
        return Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, MemoryKey.fingerprint((attempts[id] ?? []).sorted().joined(separator: ",")))
        })
    }
}
