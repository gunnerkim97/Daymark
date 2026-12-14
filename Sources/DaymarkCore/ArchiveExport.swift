import Foundation

struct ArchiveReferences: Sendable {
    private var links = [Link: Int]()

    private struct Link: Hashable, Sendable {
        let owner: ArchiveSection
        let target: ArchiveSection
        let available: Bool
    }

    func unresolvedLinks(in sections: Set<ArchiveSection>) -> Int {
        links.reduce(into: 0) { total, entry in
            let link = entry.key
            if sections.contains(link.owner), !link.available || !sections.contains(link.target) {
                total += entry.value
            }
        }
    }

    // Count links once off the main thread. Selection changes in the sheet
    // can then update immediately, even for a large library.
    init(_ draft: ArchiveContent, existing: [ArchiveSection: Set<UUID>] = [:]) {
        let proposed = draft.identifiers
        var counts = [Link: Int]()
        func reference(_ owner: ArchiveSection, _ target: ArchiveSection, _ id: UUID?) {
            guard let id, existing[target]?.contains(id) != true else { return }
            let link = Link(owner: owner, target: target, available: proposed[target]?.contains(id) == true)
            counts[link, default: 0] += 1
        }
        for project in draft.projects {
            for value in project.milestones ?? [] { reference(.projects, .tasks, value.taskID) }
        }
        for task in draft.tasks {
            reference(.tasks, .projects, task.projectID)
            reference(.tasks, .tasks, task.nextID)
            for id in task.waitsFor { reference(.tasks, .tasks, id) }
            if let parent = task.part?.originalID, parent != task.id { reference(.tasks, .tasks, parent) }
        }
        for note in draft.notes {
            reference(.notes, .projects, note.meeting?.preparation?.projectID)
            for taskID in note.relatedTaskIDs { reference(.notes, .tasks, taskID) }
            var links = Set(note.links)
            if let choices = note.referenceChoices { links.formUnion(choices.values) }
            if let decision = note.decision {
                if let id = decision.previousID { links.insert(id) }
                if let id = decision.replacedBy { links.insert(id) }
                links.formUnion(decision.sources.map(\.id))
            }
            for id in links { reference(.notes, .notes, id) }
        }
        for session in draft.focusHistory {
            reference(.focus, .tasks, session.taskID)
        }
        for question in draft.questions {
            reference(.research, .tasks, question.taskID)
            reference(.research, .notes, question.synthesisID)
            for id in question.sourceIDs { reference(.research, .notes, id) }
        }
        for view in draft.taskViews { reference(.views, .projects, view.projectID) }
        for entry in draft.diary {
            for link in entry.links {
                let target: ArchiveSection
                switch link.kind {
                case .completed, .planned: target = .tasks
                case .entry: target = .diary
                case .intention: target = .briefings
                case .focus: target = .focus
                case .highlight, .nextStep: target = .reflections
                }
                reference(.diary, target, link.sourceID)
            }
        }
        for brief in draft.briefings {
            for id in brief.taskIDs { reference(.briefings, .tasks, id) }
        }
        for goal in draft.goals {
            for measure in goal.targets {
                reference(.goals, .projects, measure.projectID)
                reference(.goals, .habits, measure.habitID)
            }
        }
        for book in draft.manuscripts {
            for source in book.draft.sources { reference(.manuscripts, .notes, source.passage.noteID) }
        }
        for card in draft.rehearsal { reference(.rehearsal, .notes, card.prompt.passage?.noteID) }
        for person in draft.people {
            for id in person.relatedTasks { reference(.people, .tasks, id) }
            for id in person.noteIDs { reference(.people, .notes, id) }
        }
        for bookmark in draft.bookmarks {
            reference(.bookmarks, .tasks, bookmark.taskID)
            for link in bookmark.links {
                switch link.target.kind {
                case .note: reference(.bookmarks, .notes, link.id)
                case .question: reference(.bookmarks, .research, link.id)
                case .run: break
                }
            }
        }
        for recording in draft.listening {
            for clip in recording.clips {
                reference(.listening, .tasks, clip.taskID)
                reference(.listening, .notes, clip.sourceID)
            }
        }
        for board in draft.canvases {
            for link in board.references {
                switch link.kind {
                case .project: reference(.canvases, .projects, link.id)
                case .task: reference(.canvases, .tasks, link.id)
                case .note: reference(.canvases, .notes, link.id)
                case .question: reference(.canvases, .research, link.id)
                case .run, .routine: break
                }
            }
        }
        links = counts
    }

    func missingSections(in sections: Set<ArchiveSection>) -> [ArchiveSection] {
        ArchiveSection.allCases.filter { target in
            !sections.contains(target) && links.keys.contains { link in
                link.available && sections.contains(link.owner) && link.target == target
            }
        }
    }
}

public struct ArchiveExport: Sendable, Identifiable {
    public let id = UUID()
    public let counts: [ArchiveSection: Int]
    public let capturedAt: Date
    private let content: ArchiveContent
    private let references: ArchiveReferences

    init(_ snapshot: ArchiveContent) {
        content = snapshot
        capturedAt = snapshot.exportedAt
        counts = snapshot.identifiers.mapValues(\.count)
        references = ArchiveReferences(snapshot)
    }

    public func unresolvedLinks(in sections: Set<ArchiveSection>) -> Int {
        references.unresolvedLinks(in: sections)
    }

    public func missingSections(in sections: Set<ArchiveSection>) -> [ArchiveSection] {
        references.missingSections(in: sections)
    }

    public func data(sections: Set<ArchiveSection> = Set(ArchiveSection.allCases).subtracting([.manuscripts, .diary])) throws -> Data {
        guard !sections.isEmpty else { throw DaymarkError("Choose content to export.") }
        var selected = content
        for section in ArchiveSection.allCases where !sections.contains(section) {
            switch section {
            case .projects: selected.projects = []
            case .tasks: selected.tasks = []
            case .notes: selected.notes = []
            case .focus: selected.focusHistory = []
            case .reflections: selected.reflections = []
            case .research: selected.questions = []
            case .views: selected.taskViews = []
            case .playbooks: selected.playbooks = []
            case .templates: selected.taskTemplates = []
            case .hours: selected.workingHours = []
            case .diary: selected.diary = []
            case .briefings: selected.briefings = []
            case .bookmarks: selected.bookmarks = []
            case .habits: selected.habits = []
            case .listening: selected.listening = []
            case .canvases: selected.canvases = []
            case .transforms: selected.transforms = []
            case .rehearsal: selected.rehearsal = []
            case .shows: selected.shows = []
            case .manuscripts: selected.manuscripts = []
            case .people: selected.people = []
            case .goals: selected.goals = []
            }
        }
        try selected.validate()
        let encoder = Database.encoder()
        encoder.outputFormatting.insert(.prettyPrinted)
        let bytes = try encoder.encode(selected)
        guard bytes.count <= ArchiveIO.maximumBytes else {
            throw DaymarkError("This export exceeds 64 MB. Choose fewer categories or use Save backup.")
        }
        return bytes
    }
}
