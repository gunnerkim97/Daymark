import CryptoKit
import Foundation
import SQLite3

private struct WorkshopAccess: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// Local-only planner. Each read sees one SQLite snapshot. An approval compares
/// all inputs and conflict indexes again while it holds the writer lock.
public struct WorkshopService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Summary: Equatable, Sendable {
        public let recipes: Int
        public let batches: Int
        public let approvals: Int
    }

    public func summary() throws -> Summary {
        try database.memoryRead {
            _ = try checkAccess()
            var recipes = 0
            var batches = 0
            var approvals = 0
            try database.memoryQuery("SELECT COUNT(*) FROM records WHERE kind=?", [WorkshopRecipe.kind]) { row in
                recipes = Int(sqlite3_column_int64(row, 0))
            }
            try database.memoryQuery("""
                SELECT COUNT(*), SUM(json_array_length(json,'$.entries')) FROM records WHERE kind=?
                """, [WorkshopRun.kind]) { row in
                    batches = Int(sqlite3_column_int64(row, 0))
                    approvals = Int(sqlite3_column_int64(row, 1))
                }
            return Summary(recipes: recipes, batches: batches, approvals: approvals)
        }
    }

    public func save(_ recipe: WorkshopRecipe, replacing original: WorkshopRecipe? = nil) throws {
        try database.transaction {
            let available = try checkAccess()
            try checkVersion(recipe, original: original)
            try verify(recipe, allowsProjects: available)
            try database.save(recipe)
        }
    }

    public func delete(_ recipe: WorkshopRecipe) throws {
        try database.transaction {
            _ = try checkAccess()
            try checkVersion(recipe, original: recipe)
            try database.delete(WorkshopRecipe.self, id: recipe.id)
        }
    }

    public func catalog(pinning ids: [UUID] = []) throws -> WorkshopCatalog {
        try database.memoryRead {
            let allowsProjects = try checkAccess()
            return try loadCatalog(ids: ids, allowsProjects: allowsProjects)
        }
    }

    /// For unsaved edits to an existing recipe pass its last saved version.
    /// A new recipe may be used once without adding it to the shelf.
    public func preview(_ recipe: WorkshopRecipe, replacing original: WorkshopRecipe? = nil) throws -> WorkshopPlan {
        try database.memoryRead {
            let allowsProjects = try checkAccess()
            try verify(recipe, allowsProjects: allowsProjects)
            if try original != nil || database.proposalSequence(WorkshopRecipe.self, id: recipe.id) != nil {
                try checkVersion(recipe, original: original ?? recipe)
            }
            let catalog = try loadCatalog(ids: recipe.automatic ? [] : recipe.noteIDs, allowsProjects: allowsProjects)
            let inputs = catalog.selected(by: recipe)
            var used = Set<String>()
            for batch in try database.all(WorkshopRun.self) {
                for entry in batch.entries {
                    used.insert(entry.fingerprint)
                    if let line = entry.lineFingerprint { used.insert(line) }
                }
            }
            let parser = WorkshopParser(recipe: recipe)
            var proposals = [WorkshopProposal]()
            var revisions = [UUID: Data]()
            var total = 0
            for input in inputs {
                guard let note = try database.get(Note.self, id: input.id),
                      !input.meeting || note.displayMeeting != nil else {
                    throw DaymarkError("A meeting changed format. Check it in Library and rebuild the preview.")
                }
                total += note.body.utf8.count
                guard total <= 4_194_304 else {
                    throw DaymarkError("This batch exceeds 4 MB. Pick fewer notes or filter by tag.")
                }
                revisions[input.id] = try revision(note)
                let tags = Set(input.tags.map(WorkshopText.tag))
                let branch = recipe.branches.first { tags.contains(WorkshopText.tag($0.tag)) }
                let target = branch?.destination ?? (recipe.includeUnmatched ? recipe.fallback : .init())
                let limit = WorkshopPlan.rowLimit - proposals.count + 1
                let actions = parser.actions(in: note, limit: limit)
                guard actions.count < limit else {
                    throw DaymarkError("More than \(WorkshopPlan.rowLimit) actions match. Narrow the notes or marker.")
                }
                for action in actions {
                    // A list item and a marked action may extract different titles
                    // from the same line. Remember both identities across recipes.
                    let key = action.fingerprint(noteID: input.id)
                    let line = action.fullLine.map { action.fingerprint(noteID: input.id, text: $0) }
                    let output = WorkshopProposal.Output(title: action.title, destination: target, deadline: action.deadline)
                    proposals.append(WorkshopProposal(
                        id: key + "/" + String(action.number), source: input, number: action.number,
                        actionID: action.meetingID, owner: action.owner, tags: recipe.copyTags ? input.tags : [],
                        branchID: branch?.id, original: output, fingerprint: key, lineFingerprint: line,
                        prior: used.contains(key) || line.map(used.contains) == true,
                        routed: branch != nil || recipe.includeUnmatched
                    ))
                }
            }

            var openTitles = Set<String>()
            if !proposals.isEmpty {
                try database.memoryQuery("""
                    SELECT json_extract(json,'$.title') FROM records
                    WHERE kind=? AND json_extract(json,'$.completedAt') IS NULL
                    """, [WorkItem.kind]) { row in
                        if let title = sqlite3_column_text(row, 0) {
                            openTitles.insert(WorkshopText.key(String(cString: title)))
                        }
                    }
            }
            return WorkshopPlan(recipe: recipe, catalog: catalog, inputs: inputs, proposals: proposals,
                                stamp: try stamp(allowsProjects), revisions: revisions, openTitles: openTitles)
        }
    }

    @discardableResult
    func checkAccess() throws -> Bool {
        let disabled = try database.all(WorkshopAccess.self, limit: 1).first?.disabled ?? []
        guard disabled.isDisjoint(with: ["workshop", "library", "tasks"]) else {
            throw DaymarkError("Enable Workshop, Library and Tasks to work with recipes.")
        }
        return !disabled.contains("projects")
    }

    func revision(_ note: Note) throws -> Data {
        Data(SHA256.hash(data: try Database.encoder().encode(note)))
    }

    func stamp(_ allowsProjects: Bool) throws -> WorkshopStamp {
        // INSERT OR REPLACE allocates a new sequence even for a same-second
        // edit and revert. COUNT also detects deletion below the newest row.
        var generations: [String: [Int64]] = [:]
        let kinds = [Note.kind, WorkshopRun.kind, WorkshopRecipe.kind, WorkItem.kind, WorkshopAccess.kind]
            + (allowsProjects ? [Project.kind] : [])
        for kind in kinds {
            try database.memoryQuery("SELECT COUNT(*), MAX(seq) FROM records WHERE kind=?", [kind]) { row in
                generations[kind] = [sqlite3_column_int64(row, 0), sqlite3_column_int64(row, 1)]
            }
        }
        return WorkshopStamp(database: database.url.standardizedFileURL, generations: generations, zone: TimeZone.current.identifier)
    }

    func requireActive(_ id: UUID?, allowed: Bool) throws {
        guard let id else { return }
        guard allowed, let project = try database.get(Project.self, id: id), !project.archived else {
            throw DaymarkError("A project is unavailable. Enable Projects or choose another destination.")
        }
    }

    private func verify(_ recipe: WorkshopRecipe, allowsProjects: Bool) throws {
        try recipe.validate()
        try requireActive(recipe.sourceProjectID, allowed: allowsProjects)
        if recipe.includeUnmatched { try requireActive(recipe.fallback.projectID, allowed: allowsProjects) }
        for route in recipe.branches {
            try requireActive(route.destination.projectID, allowed: allowsProjects)
        }
    }

    private func checkVersion(_ recipe: WorkshopRecipe, original: WorkshopRecipe?) throws {
        guard original == nil || original?.id == recipe.id,
              try database.get(WorkshopRecipe.self, id: recipe.id) == original else {
            throw DaymarkError("This recipe changed elsewhere. Open it again from Recipes.")
        }
    }

    private func loadCatalog(ids: [UUID], allowsProjects: Bool) throws -> WorkshopCatalog {
        guard ids.count <= WorkshopRecipe.batchLimit else { throw DaymarkError("Choose a smaller batch.") }
        var projects = [Project]()
        if allowsProjects {
            projects = try database.all(Project.self).filter { !$0.archived }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        // Resolve live titles and tags only. The editor never needs note bodies.
        let project = allowsProjects ? """
            COALESCE(json_extract(n.json,'$.meeting.preparation.projectID'),
              (SELECT json_extract(t.json,'$.projectID') FROM records t
               WHERE t.kind='task' AND t.id=json_extract(n.json,'$.taskID')))
            """ : "NULL"
        let query = """
            SELECT n.id, json_extract(n.json,'$.title'), json_extract(n.json,'$.tags'),
                   json_extract(n.json,'$.origin')='Meeting', \(project)
            FROM records n WHERE n.kind='note'
              AND length(CAST(n.json AS BLOB)) <= 1048576
              AND json_extract(n.json,'$.digest') IS NULL
              AND json_extract(n.json,'$.decision') IS NULL
              AND json_extract(n.json,'$.readingItemID') IS NULL
              AND ((json_extract(n.json,'$.origin') IN ('Personal','Markdown','Selection','Daymark tools','Example')
                    AND json_extract(n.json,'$.meeting') IS NULL)
                   OR (json_extract(n.json,'$.origin')='Meeting' AND json_type(n.json,'$.meeting')='object'))
            """
        var sources = [WorkshopSource]()
        func append(_ row: OpaquePointer) throws {
            func field(_ index: Int32) -> String { sqlite3_column_text(row, index).map { String(cString: $0) } ?? "" }
            guard let id = UUID(uuidString: field(0)) else { throw DaymarkError("A Library identifier is missing.") }
            let tags = try JSONDecoder().decode([String].self, from: Data(field(2).utf8))
            sources.append(WorkshopSource(id: id, title: String(field(1).prefix(400)), tags: tags,
                                          meeting: sqlite3_column_int(row, 3) != 0, projectID: UUID(uuidString: field(4))))
        }
        try database.memoryQuery(query + " ORDER BY n.seq DESC LIMIT \(WorkshopCatalog.limit + 1)", [], append)
        let hasMore = sources.count > WorkshopCatalog.limit
        if hasMore { sources.removeLast() }
        let pinned = Set(ids).subtracting(sources.map(\.id))
        for id in pinned.sorted(by: { $0.uuidString < $1.uuidString }) {
            try database.memoryQuery(query + " AND n.id=?", [id.uuidString], append)
        }
        return WorkshopCatalog(sources: sources, projects: projects, allowsProjects: allowsProjects, hasMore: hasMore)
    }
}
