import Foundation

extension MemoryService {
    /// Summaries are derived entirely from the currently readable members.
    /// Neither metadata links nor otherwise hidden source names are exposed.
    public func collections(project: UUID? = nil, limit: Int = 24, offset: Int = 0) throws -> [MemoryCollection.Summary] {
        try requireDesktop()
        return try database.memoryRead {
            let reader = try MemoryCollectionContext.reader(database)
            let fingerprint = reader.scope.fingerprint
            var result = [MemoryCollection.Summary]()
            var skip = max(offset, 0)
            let maximum = min(100, max(1, limit))
            let sql = "SELECT seq,json FROM records WHERE kind=? ORDER BY seq DESC"
            try database.memoryQuery(sql, [MemoryCollectionLink.kind]) { row in
                try Task.checkCancellation()
                guard result.count < maximum, let sequence = Int64(memoryText(row)) else { return }
                let link = try Database.decoder().decode(MemoryCollectionLink.self, from: memoryData(row, 1))
                guard (project == nil || project == link.projectID), !link.members.isEmpty,
                      link.members.count <= MemoryImport.fileLimit else { return }
                let parent = try link.projectID.flatMap { try MemoryCollectionContext.parent($0, reader: reader) }
                guard parent?.0.id == link.projectID else { return }
                var count = 0
                var title: String?
                var sample = ""
                var newest = Date.distantPast
                for member in link.members {
                    try Task.checkCancellation()
                    let key = MemorySourceKey(kind: MemoryFile.kind, id: member.id)
                    guard !reader.scope.policy.exclusions.contains(key),
                          let raw = try database.memoryRow(key) else { continue }
                    let digest = MemoryKey.digest(raw.data)
                    guard reader.scope.accepts(key, provider: .documents, revision: digest) else { continue }
                    let file = try raw.decode(MemoryFile.self)
                    guard file.id == member.id, file.projectID == link.projectID,
                          member.pathDigest == MemoryKey.fingerprint(file.name),
                          MemoryFolderWalk.validSavedName(file.name),
                          let root = file.name.split(separator: "/").first.map(String.init) else { continue }
                    // A label is always screened against its current source.
                    // Unshown siblings contribute counts only when the exact
                    // row bytes still match our reviewed revision.
                    if title == nil || member.screenedRevision != digest {
                        guard reader.allowed(raw, .documents), MemoryFolderWalk.acceptableText(file.text) else { continue }
                    }
                    if let title, !title.utf8.elementsEqual(root.utf8) { return }
                    if title == nil { sample = String(file.name.dropFirst(root.count + 1)) }
                    title = root
                    count += 1
                    newest = max(newest, file.updated)
                }
                guard let title, count > 0 else { return }
                if skip > 0 { skip -= 1; return }
                result.append(.init(id: link.id, name: title, projectID: link.projectID, projectName: parent?.0.name,
                                    sample: sample, files: count, updated: newest, sequence: sequence, database: database.url,
                                    accessFingerprint: fingerprint, projectSequence: parent?.1))
            }
            return result
        }
    }

    /// Read the directory only after checking the current access and project.
    /// Keep disk traversal outside the short workspace transactions.
    public func previewCollection(_ folder: URL, project: UUID? = nil,
                                  refreshing previous: MemoryCollection.Summary? = nil) throws -> MemoryCollection.Plan {
        try requireDesktop()
        let (snapshot, previousLink) = try database.memoryRead {
            let current = try MemoryCollectionContext(database, projectID: project)
            return (current.snapshot, try previous.map(current.link))
        }
        let walk = try MemoryFolderWalk(url: folder, matching: previousLink?.origin, named: previous?.name)
        let preview = try database.memoryRead {
            let current = try MemoryCollectionContext(database, projectID: project)
            guard snapshot == current.snapshot else { throw MemoryCollection.changed }
            var matches = [UUID]()
            let query = """
                SELECT id FROM records WHERE kind=? AND json_extract(json,'$.origin')=?
                AND COALESCE(json_extract(json,'$.projectID'),'')=?
                """
            try database.memoryQuery(query, [MemoryCollectionLink.kind, walk.identity, project?.uuidString ?? ""]) { row in
                guard let value = UUID(uuidString: memoryText(row)) else { throw MemoryCollection.changed }
                matches.append(value)
            }
            guard matches == (previousLink.map { [$0.id] } ?? []) else {
                throw DaymarkError("A separate collection can’t be started here. Check saved folders and access for this project.")
            }
            let link = previousLink ?? .init(id: UUID(), origin: walk.identity, projectID: project, members: [])
            return try MemoryCollectionInventory(link, context: current, walk: walk).plan(folder, walk: walk, link: link, context: current)
        }
        try validateCollection(preview)
        return preview
    }

    /// A lightweight gate for a still-open review when another client writes.
    /// Applying independently reopens the folder and repeats this gate.
    public func validateCollection(_ plan: MemoryCollection.Plan) throws {
        try requireDesktop()
        try database.memoryRead {
            let context = try MemoryCollectionContext(database, projectID: plan.projectID)
            guard context.snapshot == plan.workspace else { throw MemoryCollection.changed }
            try plan.verifyMembers(in: database)
        }
    }

    /// No deletion path. Missing and unverified files are always left alone.
    @discardableResult
    public func applyCollection(_ plan: MemoryCollection.Plan, selected: Set<UUID>) throws -> MemoryCollection.Outcome {
        try requireDesktop()
        if let issue = plan.issue(selecting: selected) { throw DaymarkError(issue) }
        let authority = try database.memoryRead { try MemoryCollectionContext(database, projectID: plan.projectID) }
        guard authority.snapshot == plan.workspace else { throw MemoryCollection.changed }

        // Screen exactly the JSON that will be written, before acquiring the
        // writer lock. The checked scope and all membership stamps must still
        // match inside the transaction. Reopen disk files after this work.
        var drafts = [(row: MemoryCollection.Row, file: MemoryFile, member: MemoryCollectionLink.Member)]()
        let now = Date()
        for row in plan.rows where selected.contains(row.id) {
            try Task.checkCancellation()
            guard row.selectable, let text = row.incoming else { throw MemoryCollection.changed }
            let file = try MemoryFile(id: row.id, name: row.name, text: text, projectID: plan.projectID, updated: now)
            let next = try MemorySourceRow(key: .init(file), sequence: 0, data: Database.encoder().encode(file))
            guard authority.reader.allowed(next, .documents) else { throw MemoryCollection.changed }
            drafts.append((row, file, .init(file, screenedRevision: MemoryKey.digest(next.data))))
        }
        guard drafts.count == selected.count else { throw MemoryCollection.changed }
        let walk = try MemoryFolderWalk(url: plan.folder, matching: plan.link.origin, named: plan.name,
                                        reviewed: Set(plan.rows.compactMap(\.stamp)))
        guard walk.revision == plan.diskRevision else { throw MemoryFolderWalk.changed }
        for (row, file, _) in drafts {
            try Task.checkCancellation()
            guard let fresh = walk.files.first(where: { $0.name.utf8.elementsEqual(file.name.utf8) }),
                  fresh.stamp == row.stamp, fresh.text.utf8.elementsEqual(file.text.utf8) else {
                throw MemoryFolderWalk.changed
            }
        }
        return try database.transaction {
            try Task.checkCancellation()
            let context = try MemoryCollectionContext(database, projectID: plan.projectID)
            guard context.snapshot == plan.workspace else { throw MemoryCollection.changed }
            try plan.verifyMembers(in: database)
            var link = plan.link
            let current = try database.get(MemoryCollectionLink.self, id: link.id)
            guard current == (plan.firstImport ? nil : link) else { throw MemoryCollection.changed }
            var additions = 0
            for (row, file, member) in drafts {
                try Task.checkCancellation()
                let key = MemorySourceKey(file)
                let previous = try database.memoryRow(key)
                guard row.sequence == previous?.sequence else { throw MemoryCollection.changed }
                if let previous {
                    guard row.status == .changed, let text = row.saved,
                          let index = link.members.firstIndex(where: { $0.id == row.id && $0.pathDigest == member.pathDigest }) else {
                        throw MemoryCollection.changed
                    }
                    let old = try previous.decode(MemoryFile.self)
                    guard old.projectID == link.projectID, old.id == row.id,
                          old.name.utf8.elementsEqual(row.name.utf8), old.text.utf8.elementsEqual(text.utf8) else {
                        throw MemoryCollection.changed
                    }
                    link.members[index] = member
                } else {
                    guard row.status == .new else { throw MemoryCollection.changed }
                    additions += 1
                    link.members.append(member)
                }
                try database.save(file)
            }
            try database.save(link)
            try walk.checkBeforeCommit(Set(drafts.compactMap { $0.row.stamp }))
            try Task.checkCancellation()
            return MemoryCollection.Outcome(added: additions, replaced: drafts.count - additions, collectionID: link.id)
        }
    }
}
