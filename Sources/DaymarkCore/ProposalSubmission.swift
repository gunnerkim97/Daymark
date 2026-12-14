import CryptoKit
import Foundation

public struct ProposalService: Sendable {
    let database: Database
    public init(database: Database) { self.database = database }

    static func version<T: Encodable>(_ value: T) throws -> String {
        SHA256.hash(data: try Database.encoder().encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    /// Idempotence is by a caller-supplied request UUID and its exact content.
    /// Replays of a resolved request return its existing receipt.
    public func submit(_ draft: ProposalDraft, now: Date = Date()) throws -> ChangeProposal {
        try prepare(draft, save: true, now: now)
    }

    public func preview(_ draft: ProposalDraft, now: Date = Date()) throws -> ChangeProposal {
        try prepare(draft, save: false, now: now)
    }

    private func prepare(_ draft: ProposalDraft, save: Bool, now: Date) throws -> ChangeProposal {
        guard (1...ChangeProposal.limit).contains(draft.changes.count) else {
            throw DaymarkError("Submit 1 through \(ChangeProposal.limit) changes at a time.")
        }
        let title = try Self.label(draft.title, max: 140)
        let author = try Self.label(draft.author, max: 72)
        let reason = try Self.label(draft.reason, max: 700, multiline: true)
        let digest = try Self.version(draft)
        return try database.transaction {
            if let prior = try database.get(ChangeProposal.self, id: draft.id) {
                guard prior.requestDigest == digest else {
                    throw DaymarkError("That request ID was used with different changes. Send a new request ID.")
                }
                return prior
            }
            var build = ProposalBuilder(database: database)
            for change in draft.changes { try build.add(change) }
            try build.validate()
            let value = ChangeProposal(id: draft.id, createdAt: now, title: title, author: author,
                                       reason: reason, rows: build.rows, requestDigest: digest)
            guard try Database.encoder().encode(value).count <= 192 * 1024 else {
                throw DaymarkError("Split this proposal into smaller groups.")
            }
            if !save { return value }
            try database.save(value)
            guard let saved = try database.get(ChangeProposal.self, id: draft.id) else {
                throw DaymarkError("Could not save this proposal.")
            }
            return saved
        }
    }

    static func label(_ raw: String, max: Int, multiline: Bool = false) throws -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= max, value.utf8.count <= max * 10,
              !value.unicodeScalars.contains(where: { scalar in
                  if multiline && [9, 10, 13].contains(scalar.value) { return false }
                  return CharacterSet.controlCharacters.contains(scalar) &&
                       ![0x200C, 0x200D].contains(scalar.value) || CharacterSet.newlines.contains(scalar)
              }) else {
            throw DaymarkError("Use nonempty text of up to \(max) characters without hidden controls.")
        }
        return value
    }

    static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

private struct ProposalBuilder {
    typealias Row = ChangeProposal.Row
    typealias Ref = ChangeProposal.Reference
    let database: Database
    var rows = [Row]()
    var written = [UUID: WorkItem]()
    var usedKeys = Set<String>()
    var projectNames = Set<String>()

    mutating func add(_ change: ProposalDraft.Change) throws {
        let key = change.key
        guard key.utf8.count <= 32, let initial = key.utf8.first, (97...122).contains(initial),
              key.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              usedKeys.insert(key).inserted else {
            throw DaymarkError("Give every change a distinct key of up to 32 lowercase letters, digits, hyphens or underscores. Begin with a letter.")
        }
        let reason = try change.reason.isEmpty ? "" : ProposalService.label(change.reason, max: 300, multiline: true)
        switch change.action {
        case .createProject(let raw):
            let title = try ProposalService.label(raw, max: 120)
            let normalized = ProposalService.nameKey(title)
            guard projectNames.insert(normalized).inserted,
                  try !database.all(Project.self).contains(where: { ProposalService.nameKey($0.name) == normalized }) else {
                throw DaymarkError("A project already has this name. Reference its ID or choose another name.")
            }
            rows.append(Row(key: key, reason: reason, operation: .createProject, recordID: UUID(),
                            title: title, before: nil, after: nil, note: nil, requires: [], references: [], priorSequence: nil))
        case .createTask(let patch):
            try addTask(patch, existing: nil, key: key, reason: reason)
        case .editTask(let id, let version, let patch):
            guard let task = try database.get(WorkItem.self, id: id), !task.isDone,
                  try ProposalService.version(task) == version else {
                throw DaymarkError("Read the open task again and include its latest version.")
            }
            try addTask(patch, existing: task, key: key, reason: reason)
        case .appendNote(let id, let version, let text):
            guard let note = try database.get(Note.self, id: id), let sequence = try database.proposalSequence(Note.self, id: id),
                  try ProposalService.version(note) == version else {
                throw DaymarkError("Read the note again and include its latest version.")
            }
            guard note.meeting == nil, note.decision == nil, note.digest == nil else {
                throw DaymarkError("Choose a plain note. Proposals cannot append to meetings, decisions or digests.")
            }
            let append = try ProposalService.label(text, max: 4000, multiline: true)
            guard note.body.utf8.count + append.utf8.count + 2 <= 480_000 else {
                throw DaymarkError("The resulting note would be too long.")
            }
            let delta = ChangeProposal.NoteAppend(excerpt: String(note.body.suffix(180)),
                                                  addition: append, hadText: !note.body.isEmpty,
                                                  lastUpdate: note.updatedAt, version: version)
            rows.append(Row(key: key, reason: reason, operation: .appendNote, recordID: id, title: note.title,
                            before: nil, after: nil, note: delta, requires: [], references: [], priorSequence: sequence))
        }
    }

    mutating func addTask(_ patch: ProposalDraft.TaskDelta, existing: WorkItem?, key: String, reason: String) throws {
        var item = existing ?? WorkItem(title: "")
        let before = existing.map(ChangeProposal.TaskState.init)
        if let title = patch.title { item.title = try ProposalService.label(title, max: 240) }
        if let day = patch.day { item.day = Calendar.current.startOfDay(for: day) }
        if let deadline = patch.deadline { item.deadline = Calendar.current.startOfDay(for: deadline) }
        if let minute = patch.minute { item.minute = minute }
        if let priority = patch.priority { item.priority = priority }
        if let duration = patch.duration { item.duration = duration }
        guard !item.title.isEmpty, (1...1440).contains(item.duration), (0...3).contains(item.priority),
              item.minute.map({ item.day != nil && (0..<1440).contains($0) }) ?? true,
              patch.tags.count <= 12, patch.after.count <= 12 else {
            throw DaymarkError("Check the title, planned date, start, priority and minutes. Use up to 12 tags and 12 prerequisites.")
        }
        for raw in patch.tags {
            let tag = try ProposalService.label(raw, max: 64)
            guard !tag.hasPrefix("#") else { throw DaymarkError("Specify a tag without the number sign.") }
            if !item.tags.contains(where: { ProposalService.nameKey($0) == ProposalService.nameKey(tag) }) {
                item.tags.append(tag)
            }
        }
        guard item.tags.count <= 1000 else { throw DaymarkError("This task has too many tags.") }

        var requires = [String]()
        var references = [Ref]()
        func reference(_ raw: String, kind: Ref.Kind) throws -> UUID {
            if let id = UUID(uuidString: raw) { return id }
            if let earlier = rows.first(where: { $0.key == raw }) {
                let valid = kind == .project ? earlier.operation == .createProject : earlier.after != nil
                if valid {
                    requires.append(earlier.key)
                    return earlier.recordID
                }
            }
            throw DaymarkError("Reference an existing UUID or the key of a matching change earlier in the proposal.")
        }
        if let project = patch.project { item.projectID = try reference(project, kind: .project) }
        for wait in patch.after {
            let id = try reference(wait, kind: .task)
            guard !item.waitsFor.contains(id) else { throw DaymarkError("This prerequisite is already linked.") }
            item.waitsFor = item.waitsFor + [id]
        }
        try TaskDependencies.validateLinks(of: item)
        var projects = [UUID]()
        if let old = before?.projectID { projects.append(old) }
        if let new = item.projectID, !projects.contains(new) { projects.append(new) }
        for id in projects where !rows.contains(where: { $0.operation == .createProject && $0.recordID == id }) {
            guard let project = try database.get(Project.self, id: id),
                  let sequence = try database.proposalSequence(Project.self, id: id), !project.archived else {
                throw DaymarkError("This change needs an active project.")
            }
            references.append(Ref(kind: .project, id: id, title: project.name, done: false, sequence: sequence))
        }
        for id in item.waitsFor where !rows.contains(where: { $0.operation == .createTask && $0.recordID == id }) {
            guard let parent = try database.get(WorkItem.self, id: id),
                  let sequence = try database.proposalSequence(WorkItem.self, id: id) else {
                throw DaymarkError("A prerequisite is missing. Review the task links and try again.")
            }
            references.append(Ref(kind: .task, id: id, title: parent.title, done: parent.isDone, sequence: sequence))
        }
        let after = ChangeProposal.TaskState(item)
        guard after != before else { throw DaymarkError("The task edit would make no changes.") }
        let sequence = try database.proposalSequence(WorkItem.self, id: item.id)
        rows.append(Row(key: key, reason: reason, operation: existing == nil ? .createTask : .editTask,
                        recordID: item.id, title: item.title, before: before, after: after, note: nil,
                        requires: requires, references: references, priorSequence: sequence))
        written[item.id] = item
    }

    func validate() throws {
        guard Set(rows.map(\.recordID)).count == rows.count else {
            throw DaymarkError("Combine changes to the same record into one edit.")
        }
        guard !written.isEmpty else { return }
        for row in rows {
            guard let after = row.after else { continue }
            for id in after.waitsFor where written[id] != nil && row.before?.waitsFor.contains(id) != true {
                guard let target = rows.first(where: { $0.recordID == id }), row.requires.contains(target.key) else {
                    throw DaymarkError("A new prerequisite is being edited here. Put that edit first and reference its key.")
                }
            }
        }
        let unchanged = try database.all(WorkItem.self).filter { written[$0.id] == nil }
        try TaskDependencies(unchanged + written.values).checkForCycles()
    }
}
