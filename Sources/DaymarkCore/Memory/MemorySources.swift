import Foundation

/// Build a reverse link map lazily, once per workspace read. Research and
/// Routine store the pointer on the owner, not on the generated Library note.
final class MemoryNoteOwners {
    private var byKind = [String: [UUID: [UUID]]]()

    func owners(of note: UUID, kind: String, in db: Database) throws -> [UUID] {
        if byKind[kind] == nil {
            let field = kind == ResearchQuestion.kind ? "$.synthesisID" : "$.noteID"
            var values = [UUID: [UUID]]()
            try db.memoryQuery("SELECT id,json_extract(json,?) FROM records WHERE kind=?", [field, kind]) { row in
                if let source = UUID(uuidString: memoryText(row)), let target = UUID(uuidString: memoryText(row, 1)) {
                    values[target, default: []].append(source)
                }
            }
            byKind[kind] = values
        }
        return byKind[kind]?[note] ?? []
    }
}

/// A source is projected from one workspace snapshot. Every name followed
/// across records must pass the same gates, and makes the source dependent
/// on future changes to that record. Adapters cannot read unscoped records.
struct MemorySourceReader {
    let workspace: Database
    let scope: MemoryScope
    var owners = MemoryNoteOwners()
    var dependencies = Set<String>()
    var correcting = Set<MemorySourceKey>()

    func allowed(_ raw: MemorySourceRow, _ provider: MemoryProvider) -> Bool {
        guard scope.accepts(raw.key, provider: provider, revision: MemoryKey.digest(raw.data)) else { return false }
        guard MemoryScreen.allowed(String(decoding: raw.data, as: UTF8.self)) else { return false }
        // In JSON a newline becomes a backslash and the letter n. Screening
        // only serialized bytes can miss a credential at the next line.
        guard raw.data.contains(0x5c) else { return true }
        guard let value = try? JSONSerialization.jsonObject(with: raw.data) else { return false }
        func safe(_ item: Any) -> Bool {
            if let text = item as? String { return MemoryScreen.allowed(text) }
            if let list = item as? [Any] { return list.allSatisfy(safe) }
            if let fields = item as? [String: Any] {
                return fields.allSatisfy { MemoryScreen.allowed($0.key) && safe($0.value) }
            }
            return true
        }
        return safe(value)
    }

    private mutating func follow<T: Record>(_ type: T.Type, _ id: UUID?, _ provider: MemoryProvider) throws -> T? {
        guard let id, scope.providers.contains(provider) else { return nil }
        let key = MemorySourceKey(kind: T.kind, id: id)
        dependencies.insert(key.key)
        guard let raw = try workspace.memoryRow(key), allowed(raw, provider) else { return nil }
        return try raw.decode(type)
    }

    private mutating func task(_ id: UUID?) throws -> WorkItem? {
        guard let work = try follow(WorkItem.self, id, .tasks), MemoryScreen.allowed(work.tags),
              try project(work.projectID)?.id == work.projectID else { return nil }
        return work
    }

    /// An unassigned source may appear on its own. A source whose task or
    /// project is inaccessible must never silently become unassigned.
    private mutating func assignment(_ id: UUID?) throws -> (work: WorkItem?, project: UUID?)? {
        guard let id else { return (nil, nil) }
        guard let work = try task(id) else { return nil }
        return (work, work.projectID)
    }

    private mutating func note(_ id: UUID?, entireBody: Bool = false) throws -> Note? {
        guard let id else { return nil }
        let key = MemorySourceKey(kind: Note.kind, id: id)
        dependencies.insert(key.key)
        guard scope.sourceKinds.contains(Note.kind), let raw = try workspace.memoryRow(key) else { return nil }
        guard let note = try readableNote(raw) else { return nil }
        if entireBody && note.origin == "Research", try raw.decode(Note.self).body != note.body { return nil }
        return note
    }

    private mutating func owner<T: Record>(_ type: T.Type, for note: Note, provider: MemoryProvider) throws -> T? {
        guard scope.providers.contains(provider) else { return nil }
        let ids = try owners.owners(of: note.id, kind: T.kind, in: workspace)
        for id in ids { dependencies.insert(MemorySourceKey(kind: T.kind, id: id).key) }
        guard ids.count == 1 else { return nil }
        return try follow(type, ids.first, provider)
    }

    private mutating func readableNote(_ raw: MemorySourceRow) throws -> Note? {
        var note = try raw.decode(Note.self)
        guard MemoryScreen.allowed(note.tags) else { return nil }
        if note.decision != nil || note.origin == "Decision" {
            guard note.decision?.valid(in: note) == true, allowed(raw, .decisions) else { return nil }
        } else if note.meeting != nil || note.origin == "Meeting" {
            guard allowed(raw, .meetings) else { return nil }
        } else {
            guard allowed(raw, .library) else { return nil }
            if note.origin == "Research" {
                // The saved response is followed by copied excerpts, URLs
                // and titles. Only the verified response belongs here.
                guard let question = try owner(ResearchQuestion.self, for: note, provider: .research),
                      question.taskID == note.taskID, question.synthesisID == note.id,
                      note.title == "Answer to “" + question.title + "”",
                      let response = question.bibliography?.originalText(in: note) else { return nil }
                note.body = response
            } else if note.digest != nil || note.origin == "Routine" {
                // Edited and task digests may retain excluded task names.
                guard case .reading = note.displayDigest,
                      let run = try owner(RoutineRun.self, for: note, provider: .routines), run.finishedAt != nil,
                      let routine = try follow(Routine.self, run.routineID, .routines),
                      routine.taskID == note.taskID, note.title.hasPrefix(routine.title + " — ") else { return nil }
            }
        }
        return note
    }

    private mutating func project(_ id: UUID?) throws -> Project? {
        try follow(Project.self, id, .projects)
    }

    mutating func project(_ raw: MemorySourceRow) throws -> SourceProjection? {
        guard scope.sourceKinds.contains(raw.key.kind), !scope.policy.exclusions.contains(raw.key) else { return nil }
        switch raw.key.kind {
        case Project.kind where allowed(raw, .projects):
            let value = try raw.decode(Project.self)
            let anchor = MemoryEntity.record(.project, value.name, value.id)
            var out = SourceProjection(raw, title: value.name, project: value.id, date: value.createdAt)
            out.append(anchor, "has_status", MemoryEntity(.value, value.archived ? "Archived" : "Active"), .semantic,
                       "archived", String(value.archived))
            out.read(value.details, anchor: anchor, field: "details")
            return out

        case WorkItem.kind where allowed(raw, .tasks):
            let item = try raw.decode(WorkItem.self)
            guard MemoryScreen.allowed(item.tags) else { return nil }
            let parent = try project(item.projectID)
            guard parent?.id == item.projectID else { return nil }
            let anchor = MemoryEntity.record(.task, item.title, item.id)
            let category: MemoryClass = item.isDone ? .episodic : .prospective
            var out = SourceProjection(raw, title: item.title, project: parent?.id, date: item.completedAt ?? item.createdAt)
            if let parent {
                out.append(anchor, "belongs_to", .record(.project, parent.name, parent.id), category, "projectID", parent.id.uuidString, linkedName: true)
            }
            out.append(anchor, "has_status", MemoryEntity(.value, item.isDone ? "Completed" : "Open"), category,
                       "title", item.title, from: item.completedAt)
            for (field, day, predicate) in [("day", item.day, "is_scheduled_for"), ("deadline", item.deadline, "has_deadline")] {
                guard let day else { continue }
                let value = DiaryDay.key(day)
                out.append(anchor, predicate, MemoryEntity(.value, value), category, field, value)
            }
            for id in item.waitsFor {
                if let other = try task(id), other.projectID == item.projectID {
                    out.append(anchor, "depends_on", .record(.task, other.title, id), category, "prerequisites", id.uuidString, linkedName: true)
                }
            }
            out.tags(item.tags, anchor)
            out.read(item.notes, anchor: anchor, field: "notes")
            for (index, step) in item.steps.enumerated() {
                out.append(anchor, "has_step", MemoryEntity(.process, step.title), .procedural, "steps[\(index)].title", step.title)
            }
            return out

        case Note.kind:
            guard let value = try readableNote(raw) else { return nil }
            return try library(value, raw)

        case ResearchQuestion.kind where allowed(raw, .research):
            let value = try raw.decode(ResearchQuestion.self)
            guard let (work, projectID) = try assignment(value.taskID) else { return nil }
            let anchor = MemoryEntity.record(.question, value.title, value.id)
            var out = SourceProjection(raw, title: value.title, project: projectID, date: value.updatedAt)
            out.link(work)
            let answer = try note(value.synthesisID)
            if let answer, try sameProject(answer, projectID) {
                out.append(anchor, "answered_by", .record(.note, answer.title, answer.id), .semantic, "synthesisID", answer.id.uuidString, linkedName: true)
            } else if value.synthesisID == nil {
                out.append(anchor, "has_status", MemoryEntity(.value, "Unresolved"), .prospective, "title", value.title)
            }
            for id in value.sourceIDs {
                if let source = try note(id), try sameProject(source, projectID) {
                    out.append(anchor, "investigates", .record(.note, source.title, id), .semantic, "sourceIDs", id.uuidString, linkedName: true)
                }
            }
            return out

        case DailyRecord.kind: return try contribution(ReflectionMemory.self, from: raw)
        case OutcomeGoal.kind: return try contribution(GoalMemory.self, from: raw)

        case BriefPlan.kind where allowed(raw, .plans):
            let value = try raw.decode(BriefPlan.self)
            guard let day = DiaryDay.date(value.dayKey) else { return nil }
            let anchor = MemoryEntity.record(.event, "Intention " + value.dayKey, value.id)
            var out = SourceProjection(raw, title: anchor.name, project: nil, date: day)
            out.read(value.intention, anchor: anchor, field: "intention", category: .prospective)
            for id in value.taskIDs {
                if let item = try task(id), item.projectID == nil {
                    out.append(anchor, "prioritizes", .record(.task, item.title, id), .prospective, "taskIDs", id.uuidString, linkedName: true)
                }
            }
            return out

        case FocusSession.kind where allowed(raw, .focus):
            let value = try raw.decode(FocusSession.self)
            guard !value.isBreak, let ended = value.endedAt else { return nil }
            guard let (work, projectID) = try assignment(value.taskID) else { return nil }
            let anchor = MemoryEntity.record(.event, value.title, value.id)
            var out = SourceProjection(raw, title: value.title, project: projectID, date: ended)
            out.append(anchor, "focused_seconds", MemoryEntity(.value, String(value.accumulated)), .episodic,
                       "accumulated", String(value.accumulated))
            out.link(work)
            if let cue = value.cue { out.read(cue, anchor: anchor, field: "cue", category: .prospective) }
            return out

        case DiaryEntry.kind where allowed(raw, .diary):
            let value = try raw.decode(DiaryEntry.self)
            guard let day = DiaryDay.date(value.dayKey) else { return nil }
            var out = SourceProjection(raw, title: value.heading, project: nil, date: day)
            let anchor = MemoryEntity.record(.event, "Diary " + value.dayKey, value.id)
            out.read(value.title, anchor: anchor, field: "title", category: .episodic)
            out.read(value.text, anchor: anchor, field: "text", category: .episodic)
            return out

        case MemoryFile.kind where allowed(raw, .documents):
            let value = try raw.decode(MemoryFile.self)
            let parent = try project(value.projectID)
            guard parent?.id == value.projectID else { return nil }
            var out = SourceProjection(raw, title: value.name, project: parent?.id, date: value.updated)
            out.document(value)
            return out

        case MemoryEntry.kind where allowed(raw, .statements):
            let value = try raw.decode(MemoryEntry.self)
            let parent = try project(value.projectID)
            guard parent?.id == value.projectID else { return nil }
            var out = SourceProjection(raw, title: value.subject, project: parent?.id, date: value.createdAt)
            let human = value.method == .person
            if let link = value.copiedSubject {
                guard human, value.citation == nil,
                      try verifies(link, for: value, source: raw.key) else { return nil }
            }
            if let citation = value.citation {
                dependencies.insert(citation.source.key)
                guard citation.source.kind != MemoryEntry.kind, scope.sourceKinds.contains(citation.source.kind),
                      let source = try workspace.memoryRow(citation.source),
                      let projected = try project(source), projected.project == parent?.id,
                      projected.revision == citation.revision,
                      let proof = projected.observations.map(\.evidence).first(where: { $0 == citation }) else { return nil }
                let evidence = MemoryEvidence(source: proof.source, title: proof.title, revision: proof.revision,
                                              location: proof.location, quote: proof.quote, method: value.method,
                                              trust: human ? .statement : .proposal, confidence: human ? 1 : 0.55,
                                              recordedAt: value.createdAt)
                out.observations.append(MemoryObservation(subject: MemoryEntity(.concept, value.subject),
                    predicate: MemoryPredicate(rawValue: value.predicate), object: MemoryEntity(.concept, value.object),
                    project: parent?.id, category: value.category, evidence: evidence,
                    validFrom: value.starts, validUntil: value.ends, negated: value.negated, entryID: value.id,
                    entryRevision: out.revision))
                return out
            }
            out.append(MemoryEntity(.concept, value.subject), value.predicate, MemoryEntity(.concept, value.object),
                       value.category, value.details.isEmpty ? "object" : "details", value.details.isEmpty ? value.object : value.details,
                       trust: human ? .statement : .proposal, method: value.method, confidence: human ? 1 : 0.5,
                       from: value.starts, until: value.ends, negated: value.negated)
            return out

        default: return try automation(raw)
        }
    }

    private mutating func verifies(_ link: MemorySubjectLink, for entry: MemoryEntry, source: MemorySourceKey) throws -> Bool {
        // Keep this reader across the recursion so a change to any ancestor
        // also reprojects each dependent correction, even after a restart.
        dependencies.insert(link.origin.key)
        guard correcting.count < 32, correcting.insert(source).inserted else { return false }
        defer { correcting.remove(source) }
        guard scope.sourceKinds.contains(link.origin.kind),
              let row = try workspace.memoryRow(link.origin), let original = try project(row),
              original.project == entry.projectID else { return false }
        if let id = link.splitID {
            guard let split = try workspace.get(MemoryAlias.self, id: id) else { return false }
            return split.project == original.project && split.target.name == entry.subject &&
                original.observations.contains {
                    $0.evidence.source == split.source && ($0.subject.id == link.entity || $0.object.id == link.entity)
                }
        }
        return original.observations.contains { observation in
            [observation.subject, observation.object].contains { $0.id == link.entity && $0.name == entry.subject }
        }
    }

    private mutating func sameProject(_ value: Note, _ projectID: UUID?) throws -> Bool {
        guard let assigned = try assignment(value.taskID) else { return false }
        return assigned.project == projectID
    }

    private mutating func library(_ value: Note, _ raw: MemorySourceRow) throws -> SourceProjection? {
        guard let (work, projectID) = try assignment(value.taskID) else { return nil }
        let anchor = MemoryEntity.record(.note, value.title, value.id)
        var out = SourceProjection(raw, title: value.title, project: projectID, date: value.updatedAt)
        out.link(work)
        out.tags(value.tags, anchor)
        if let decision = value.decision {
            let subject = MemoryEntity(.topic, decision.topic, key: MemoryKey.make("e", "decision", decision.seriesID.uuidString))
            var expiry: Date? = decision.replacedBy == nil && !decision.retired ? nil : value.updatedAt
            if let next = try note(decision.replacedBy), try sameProject(next, projectID) { expiry = next.createdAt }
            out.append(subject, "decided", anchor, .decision, "title", value.title,
                       trust: .statement, from: value.createdAt, until: expiry)
            out.read(value.body, anchor: anchor, field: "body", category: .decision, until: expiry, from: value.createdAt)
            if let before = try note(decision.previousID), try sameProject(before, projectID) {
                out.append(anchor, "replaces", .record(.note, before.title, before.id), .decision,
                           "decision.previousID", before.id.uuidString, from: value.createdAt, until: expiry, linkedName: true)
            }
        } else if let meeting = value.meeting {
            out.read(meeting.agenda, anchor: anchor, field: "meeting.agenda", category: .episodic)
            out.read(meeting.discussion, anchor: anchor, field: "meeting.discussion", category: .episodic)
            out.read(meeting.decisions, anchor: anchor, field: "meeting.decisions", category: .decision)
            for (i, action) in meeting.actions.enumerated() {
                let step = MemoryEntity.record(.event, action.title, action.id)
                out.append(anchor, "committed_to", step, .prospective, "meeting.actions[\(i)].title", action.title, trust: .statement)
                out.append(step, "has_owner", MemoryEntity(.person, action.owner), .prospective,
                           "meeting.actions[\(i)].owner", action.owner, trust: .statement)
                if let task = try task(action.taskID), task.projectID == projectID {
                    out.append(step, "tracked_in", .record(.task, task.title, task.id), .prospective, "meeting.actions[\(i)].taskID", task.id.uuidString, linkedName: true)
                }
            }
        } else {
            out.read(value.body, anchor: anchor, field: "body")
        }
        if value.body.isEmpty {
            out.append(anchor, "titled", MemoryEntity(.value, value.title), .semantic, "title", value.title)
        }
        for id in value.links {
            if let other = try note(id), try sameProject(other, projectID) {
                out.append(anchor, "links_to", .record(.note, other.title, id), .semantic, "links", id.uuidString, linkedName: true)
            }
        }
        return out
    }
}

extension MemorySourceReader {
    /// Validate a newly approved run without requiring every separate
    /// conversation grant to have been made in a particular order.
    mutating func checkAssignment(_ key: MemorySourceKey) throws {
        guard let row = try workspace.memoryRow(key), allowed(row, .sessions),
              let run = try? row.decode(AgentRun.self), run.status.isTerminal,
              let selected = try assignment(run.taskID), scope.permitsRun(run, project: selected.project) else {
            throw DaymarkError("The run, task or project is unavailable. Review the source choices again.")
        }
    }

    /// A reply can repeat any attached note, earlier answer or comparison
    /// excerpt. Follow explicit inputs only, checking the same grant and
    /// project constraints even when several turns share an ancestor.
    private mutating func permitsConversation(_ run: AgentRun, project: UUID?) throws -> Bool {
        var pending = [run]
        var seen = Set<UUID>()
        while let item = pending.popLast() {
            guard seen.insert(item.id).inserted else { continue }
            if item.id != run.id {
                guard let parent = try assignment(item.taskID), parent.project == project else { return false }
            }
            // A task transfer leaves the run bytes unchanged. Check the
            // original assignment for every reply and comparison ancestor.
            guard scope.permitsRun(item, project: project) else { return false }
            for id in item.noteIDs {
                guard let attached = try note(id, entireBody: true), try sameProject(attached, project) else { return false }
            }
            if let id = item.parentRunID {
                guard let previous = try follow(AgentRun.self, id, .sessions),
                      previous.status == .completed else { return false }
                pending.append(previous)
            }
            if let receipt = item.comparison {
                guard receipt.passages(in: item.prompt) != nil else { return false }
                for source in receipt.references {
                    guard let previous = try follow(AgentRun.self, source.runID, .sessions),
                          source.matches(previous) else { return false }
                    pending.append(previous)
                }
            }
        }
        return true
    }

    private mutating func automation(_ raw: MemorySourceRow) throws -> SourceProjection? {
        switch raw.key.kind {
        case Playbook.kind: return try contribution(PlaybookMemory.self, from: raw)
        case Routine.kind where allowed(raw, .routines):
            let item = try raw.decode(Routine.self)
            guard let (work, projectID) = try assignment(item.taskID) else { return nil }
            var out = SourceProjection(raw, title: item.title, project: projectID, date: .distantPast)
            let anchor = MemoryEntity.record(.routine, item.title, item.id)
            out.append(anchor, "performs", MemoryEntity(.process, item.action.title), .procedural, "action", item.action.rawValue)
            out.link(work)
            return out
        case RoutineRun.kind where allowed(raw, .routines):
            let item = try raw.decode(RoutineRun.self)
            guard let routine = try follow(Routine.self, item.routineID, .routines), let date = item.finishedAt else { return nil }
            guard let (_, projectID) = try assignment(routine.taskID) else { return nil }
            var out = SourceProjection(raw, title: routine.title, project: projectID, date: date)
            let anchor = MemoryEntity.record(.event, routine.title, item.id)
            let category: MemoryClass = item.status.needsAttention ? .negative : .episodic
            out.append(anchor, "ran", .record(.routine, routine.title, routine.id), category, "routineID", routine.id.uuidString)
            out.append(anchor, "has_status", MemoryEntity(.value, item.status.rawValue), category, "status", item.status.rawValue)
            if let saved = try note(item.noteID), try sameProject(saved, projectID) {
                out.append(anchor, "collected", .record(.note, saved.title, saved.id), category, "noteID", saved.id.uuidString)
            }
            return out
        case AgentRun.kind where allowed(raw, .sessions):
            let item = try raw.decode(AgentRun.self)
            guard item.status.isTerminal, let (work, projectID) = try assignment(item.taskID),
                  try permitsConversation(item, project: projectID) else { return nil }
            var out = SourceProjection(raw, title: item.title, project: projectID, date: item.finishedAt ?? item.updatedAt)
            let anchor = MemoryEntity.record(.session, item.title, item.id)
            let category: MemoryClass = item.status == .failed ? .negative : .episodic
            out.link(work)
            out.append(anchor, "has_status", MemoryEntity(.value, item.status.rawValue), category, "status", item.status.rawValue)
            out.read(item.output, anchor: anchor, field: "output", category: category, method: .worker, trust: .inference)
            out.read(item.summary, anchor: anchor, field: "summary", category: category, method: .worker, trust: .inference)
            for (i, event) in (item.activity ?? []).enumerated() where event.summary != item.summary {
                out.read(event.summary, anchor: anchor, field: "activity[\(i)].summary", category: category, method: .worker, trust: .inference)
            }
            return out
        default: return nil
        }
    }
}

private extension SourceProjection {
    mutating func tags(_ names: [String], _ entity: MemoryEntity) {
        for name in names {
            append(entity, "tagged", MemoryEntity(.topic, name), .semantic, "tags", name)
        }
    }
    mutating func link(_ task: WorkItem?) {
        guard let task else { return }
        let kind: MemoryEntity.Kind = switch source.kind {
        case AgentRun.kind: .session
        case ResearchQuestion.kind: .question
        case Note.kind: .note
        case Routine.kind: .routine
        default: .event
        }
        append(.record(kind, title, source.id), "concerns", .record(.task, task.title, task.id),
               .semantic, "taskID", task.id.uuidString, linkedName: true)
    }
}

extension MemorySourceReader {
    private mutating func contribution<A: MemoryModuleAdapter>(_ adapter: A.Type,
                                                              from raw: MemorySourceRow) throws -> SourceProjection? {
        guard A.Item.kind == raw.key.kind, A.provider.sources.contains(A.Item.kind),
              allowed(raw, A.provider) else { return nil }
        let item = try raw.decode(A.Item.self)
        guard let description = A.describe(item) else { return nil }
        let parent = try project(description.project?.id)
        guard parent?.id == description.project?.id else { return nil }
        var writer = MemoryContribution(raw, description, parent: parent)
        A.emit(item, into: &writer)
        return writer.projection
    }
}
