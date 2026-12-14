import Foundation

/// A source is projected from one workspace snapshot. Every name followed
/// across records must pass the same gates, and makes the source dependent
/// on future changes to that record. Adapters cannot read unscoped records.
struct MemorySourceReader {
    let workspace: Database
    let scope: MemoryScope
    var dependencies = Set<String>()

    private func allowed(_ raw: MemorySourceRow, _ provider: MemoryProvider) -> Bool {
        guard scope.accepts(raw.key, provider: provider, revision: MemoryKey.digest(raw.data)) else { return false }
        return MemoryScreen.allowed(String(decoding: raw.data, as: UTF8.self))
    }

    private mutating func follow<T: Record>(_ type: T.Type, _ id: UUID?, _ provider: MemoryProvider) throws -> T? {
        guard let id, scope.providers.contains(provider) else { return nil }
        let key = MemorySourceKey(kind: T.kind, id: id)
        dependencies.insert(key.key)
        guard let raw = try workspace.memoryRow(key), allowed(raw, provider) else { return nil }
        let value = try raw.decode(type)
        if let task = value as? WorkItem, !MemoryScreen.allowed(task.tags) || excludedProject(task.projectID) { return nil }
        return value
    }

    private func excludedProject(_ id: UUID?) -> Bool {
        guard let id else { return false }
        return scope.policy.exclusions.contains(.init(kind: Project.kind, id: id))
    }

    private mutating func task(_ id: UUID?) throws -> WorkItem? {
        try follow(WorkItem.self, id, .tasks)
    }

    private mutating func note(_ id: UUID?) throws -> Note? {
        guard let id else { return nil }
        let key = MemorySourceKey(kind: Note.kind, id: id)
        dependencies.insert(key.key)
        guard scope.sourceKinds.contains(Note.kind), let raw = try workspace.memoryRow(key) else { return nil }
        let note = try raw.decode(Note.self)
        guard permits(raw, note) else { return nil }
        return note
    }

    private func permits(_ raw: MemorySourceRow, _ note: Note) -> Bool {
        guard MemoryScreen.allowed(note.tags) else { return false }
        if note.decision != nil { return allowed(raw, .decisions) }
        if note.meeting != nil { return allowed(raw, .meetings) }
        if note.digest != nil || note.origin == "Routine" {
            guard scope.providers.contains(.routines), scope.providers.contains(.library) else { return false }
            if case .tasks = note.digest { return false }  // task summaries may contain an excluded task
        }
        return allowed(raw, .library)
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
            guard MemoryScreen.allowed(item.tags), !excludedProject(item.projectID) else { return nil }
            let parent = try project(item.projectID)
            let anchor = MemoryEntity.record(.task, item.title, item.id)
            let category: MemoryClass = item.isDone ? .episodic : .prospective
            var out = SourceProjection(raw, title: item.title, project: parent?.id, date: item.completedAt ?? item.createdAt)
            if let parent {
                out.append(anchor, "belongs_to", .record(.project, parent.name, parent.id), category, "projectID", parent.id.uuidString)
            }
            out.append(anchor, "has_status", MemoryEntity(.value, item.isDone ? "Completed" : "Open"), category,
                       "title", item.title, from: item.completedAt)
            for (field, day, predicate) in [("day", item.day, "is_scheduled_for"), ("deadline", item.deadline, "has_deadline")] {
                guard let day else { continue }
                let value = DiaryDay.key(day)
                out.append(anchor, predicate, MemoryEntity(.value, value), category, field, value)
            }
            for id in item.waitsFor {
                if let other = try task(id), (try project(other.projectID))?.id == parent?.id {
                    out.append(anchor, "depends_on", .record(.task, other.title, id), category, "prerequisites", id.uuidString)
                }
            }
            out.tags(item.tags, anchor)
            out.read(item.notes, anchor: anchor, field: "notes")
            for (index, step) in item.steps.enumerated() {
                out.append(anchor, "has_step", MemoryEntity(.process, step.title), .procedural, "steps[\(index)].title", step.title)
            }
            return out

        case Note.kind:
            let value = try raw.decode(Note.self)
            guard permits(raw, value) else { return nil }
            return try library(value, raw)

        case ResearchQuestion.kind where allowed(raw, .research):
            let value = try raw.decode(ResearchQuestion.self)
            let work = try task(value.taskID)
            let parent = try project(work?.projectID)
            let anchor = MemoryEntity.record(.question, value.title, value.id)
            var out = SourceProjection(raw, title: value.title, project: parent?.id, date: value.updatedAt)
            out.link(work)
            let answer = try note(value.synthesisID)
            if let answer, try sameProject(answer, parent?.id) {
                out.append(anchor, "answered_by", .record(.note, answer.title, answer.id), .semantic, "synthesisID", answer.id.uuidString)
            } else if value.synthesisID == nil {
                out.append(anchor, "has_status", MemoryEntity(.value, "Unresolved"), .prospective, "title", value.title)
            }
            for id in value.sourceIDs {
                if let source = try note(id), try sameProject(source, parent?.id) {
                    out.append(anchor, "investigates", .record(.note, source.title, id), .semantic, "sourceIDs", id.uuidString)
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
                    out.append(anchor, "prioritizes", .record(.task, item.title, id), .prospective, "taskIDs", id.uuidString)
                }
            }
            return out

        case FocusSession.kind where allowed(raw, .focus):
            let value = try raw.decode(FocusSession.self)
            guard !value.isBreak, let ended = value.endedAt else { return nil }
            let work = try task(value.taskID)
            guard work != nil || value.taskID == nil else { return nil }
            let parent = try project(work?.projectID)
            let anchor = MemoryEntity.record(.event, value.title, value.id)
            var out = SourceProjection(raw, title: value.title, project: parent?.id, date: ended)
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
            guard !excludedProject(value.projectID) else { return nil }
            let parent = try project(value.projectID)
            var out = SourceProjection(raw, title: value.name, project: parent?.id, date: value.updated)
            out.document(value)
            return out

        case MemoryEntry.kind where allowed(raw, .statements):
            let value = try raw.decode(MemoryEntry.self)
            guard !excludedProject(value.projectID) else { return nil }
            let parent = try project(value.projectID)
            var out = SourceProjection(raw, title: value.subject, project: parent?.id, date: value.createdAt)
            let human = value.method == .person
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
                    validFrom: value.starts, validUntil: value.ends, negated: value.negated))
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

    private mutating func sameProject(_ value: Note, _ projectID: UUID?) throws -> Bool {
        let work = try task(value.taskID)
        return try project(work?.projectID)?.id == projectID
    }

    private mutating func library(_ value: Note, _ raw: MemorySourceRow) throws -> SourceProjection {
        let work = try task(value.taskID)
        let parent = try project(work?.projectID)
        let anchor = MemoryEntity.record(.note, value.title, value.id)
        var out = SourceProjection(raw, title: value.title, project: parent?.id, date: value.updatedAt)
        out.link(work)
        out.tags(value.tags, anchor)
        if let decision = value.decision {
            guard decision.valid(in: value) else { return out }
            let subject = MemoryEntity(.topic, decision.topic, key: MemoryKey.make("e", "decision", decision.seriesID.uuidString))
            let next = try note(decision.replacedBy)
            let expiry = decision.replacedBy == nil && !decision.retired ? nil : next?.createdAt ?? value.updatedAt
            out.append(subject, "decided", anchor, .decision, "title", value.title,
                       trust: .statement, from: value.createdAt, until: expiry)
            out.read(value.body, anchor: anchor, field: "body", category: .decision, until: expiry, from: value.createdAt)
            if let before = try note(decision.previousID), try sameProject(before, parent?.id) {
                out.append(anchor, "replaces", .record(.note, before.title, before.id), .decision,
                           "decision.previousID", before.id.uuidString, from: value.createdAt, until: expiry)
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
                if let task = try task(action.taskID), try project(task.projectID)?.id == parent?.id {
                    out.append(step, "tracked_in", .record(.task, task.title, task.id), .prospective, "meeting.actions[\(i)].taskID", task.id.uuidString)
                }
            }
        } else {
            out.read(value.body, anchor: anchor, field: "body")
        }
        if value.body.isEmpty {
            out.append(anchor, "titled", MemoryEntity(.value, value.title), .semantic, "title", value.title)
        }
        for id in value.links {
            if let other = try note(id), try sameProject(other, parent?.id) {
                out.append(anchor, "links_to", .record(.note, other.title, id), .semantic, "links", id.uuidString)
            }
        }
        return out
    }
}

extension MemorySourceReader {
    private mutating func automation(_ raw: MemorySourceRow) throws -> SourceProjection? {
        switch raw.key.kind {
        case Playbook.kind: return try contribution(PlaybookMemory.self, from: raw)
        case Routine.kind where allowed(raw, .routines):
            let item = try raw.decode(Routine.self)
            let work = try task(item.taskID)
            let parent = try project(work?.projectID)
            var out = SourceProjection(raw, title: item.title, project: parent?.id, date: .distantPast)
            let anchor = MemoryEntity.record(.routine, item.title, item.id)
            out.append(anchor, "performs", MemoryEntity(.process, item.action.title), .procedural, "action", item.action.rawValue)
            out.link(work)
            return out
        case RoutineRun.kind where allowed(raw, .routines):
            let item = try raw.decode(RoutineRun.self)
            guard let routine = try follow(Routine.self, item.routineID, .routines), let date = item.finishedAt else { return nil }
            let work = try task(routine.taskID)
            let parent = try project(work?.projectID)
            var out = SourceProjection(raw, title: routine.title, project: parent?.id, date: date)
            let anchor = MemoryEntity.record(.event, routine.title, item.id)
            let category: MemoryClass = item.status.needsAttention ? .negative : .episodic
            out.append(anchor, "ran", .record(.routine, routine.title, routine.id), category, "routineID", routine.id.uuidString)
            out.append(anchor, "has_status", MemoryEntity(.value, item.status.rawValue), category, "status", item.status.rawValue)
            if let saved = try note(item.noteID), try sameProject(saved, parent?.id) {
                out.append(anchor, "collected", .record(.note, saved.title, saved.id), category, "noteID", saved.id.uuidString)
            }
            return out
        case AgentRun.kind where allowed(raw, .sessions):
            let item = try raw.decode(AgentRun.self)
            guard item.status.isTerminal else { return nil }
            let work = try task(item.taskID)
            let parent = try project(work?.projectID)
            var out = SourceProjection(raw, title: item.title, project: parent?.id, date: item.finishedAt ?? item.updatedAt)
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
               .semantic, "taskID", task.id.uuidString)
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
