import Foundation

/// Read authority and freshness from one SQLite snapshot. Only the chosen
/// project, saved document rows, membership and permissions affect this review.
struct MemoryCollectionContext {
    let reader: MemorySourceReader
    let project: Project?
    let snapshot: MemoryCollection.Snapshot

    static func reader(_ db: Database) throws -> MemorySourceReader {
        let scope = try MemoryScope(db, access: .desktop)
        guard scope.providers.contains(.documents) else {
            throw DaymarkError("Enable Imported files in Memory settings to review a folder.")
        }
        return MemorySourceReader(workspace: db, scope: scope)
    }

    static func parent(_ id: UUID, reader: MemorySourceReader) throws -> (Project, Int64)? {
        let key = MemorySourceKey(kind: Project.kind, id: id)
        guard let row = try reader.workspace.memoryRow(key), reader.allowed(row, .projects) else { return nil }
        let project = try row.decode(Project.self)
        guard project.id == id else { return nil }
        return (project, row.sequence)
    }

    init(_ db: Database, projectID: UUID?) throws {
        let sourceReader = try Self.reader(db)
        reader = sourceReader
        let target = try projectID.flatMap { try Self.parent($0, reader: sourceReader) }
        guard target?.0.id == projectID else { throw DaymarkError("Choose a project that Memory can use.") }
        project = target?.0
        let attrs = try FileManager.default.attributesOfItem(atPath: db.url.path)
        guard let number = attrs[.systemFileNumber] as? NSNumber else { throw MemoryCollection.changed }
        snapshot = try .init(database: db.url, fileID: number.uint64Value, fingerprint: reader.scope.fingerprint,
                             counts: db.memoryCounts([MemoryCollectionLink.kind, MemoryFile.kind, MemoryPolicy.kind, "preferences"]),
                             parentSequence: target?.1)
    }

    func link(_ summary: MemoryCollection.Summary) throws -> MemoryCollectionLink {
        guard summary.database == snapshot.database, summary.projectID == project?.id,
              summary.accessFingerprint == snapshot.fingerprint, summary.projectSequence == snapshot.parentSequence,
              let row = try reader.workspace.memoryRow(.init(kind: MemoryCollectionLink.kind, id: summary.id)),
              row.sequence == summary.sequence else { throw MemoryCollection.changed }
        let link = try row.decode(MemoryCollectionLink.self)
        guard link.id == summary.id, link.projectID == summary.projectID,
              (1...MemoryImport.fileLimit).contains(link.members.count),
              Set(link.members.map(\.id)).count == link.members.count else { throw MemoryCollection.changed }
        return link
    }
}

/// A project-local inventory. Never put suppressed names, content, IDs, or
/// reasons for ineligibility on a public review row.
struct MemoryCollectionInventory {
    private struct Saved {
        let file: MemoryFile
        let sequence: Int64
        let digest: String
    }
    private var saved = [Data: Saved]()
    private var hiddenNames = Set<String>()
    private var hiddenContent = Set<String>()
    private var names = [String: Set<UUID>]()
    private var content = [String: Set<UUID>]()
    private var storedBytes = 0
    private var revisions = [UUID: String]()

    init(_ link: MemoryCollectionLink, context: MemoryCollectionContext, walk: MemoryFolderWalk) throws {
        let reader = context.reader
        let indexed = Dictionary(uniqueKeysWithValues: link.members.map { ($0.id, $0.pathDigest) })
        let knownPaths = Set(walk.files.map { MemoryFolderWalk.folded($0.name) })
        let knownDigests = Set(walk.files.map(\.digest))
        // Other projects cannot influence either duplicate checks or the
        // statuses returned to this folder. Only retain text for live members.
        let query = """
            SELECT id,seq,json FROM records WHERE kind=?
            AND COALESCE(json_extract(json,'$.projectID'),'')=?
            """
        try reader.workspace.memoryQuery(query, [MemoryFile.kind, link.projectID?.uuidString ?? ""]) { row in
            try Task.checkCancellation()
            guard let id = UUID(uuidString: memoryText(row)), let sequence = Int64(memoryText(row, 1)) else {
                throw MemoryCollection.changed
            }
            let source = MemorySourceRow(key: .init(kind: MemoryFile.kind, id: id), sequence: sequence, data: memoryData(row, 2))
            let file = try source.decode(MemoryFile.self)
            guard id == file.id, file.projectID == link.projectID else { throw MemoryCollection.changed }
            let folded = MemoryFolderWalk.folded(file.name)
            let digest = MemoryKey.fingerprint(file.text)
            if let binding = indexed[id] {
                guard binding == MemoryKey.fingerprint(file.name) else { throw MemoryCollection.changed }
                revisions[id] = MemoryKey.digest(source.data)
                storedBytes += file.text.utf8.count
                guard storedBytes <= MemoryImport.byteLimit else { throw MemoryCollection.changed }
            } else if !knownPaths.contains(folded) && !knownDigests.contains(digest) {
                return
            }
            guard reader.allowed(source, .documents),
                  knownDigests.contains(digest) || MemoryFolderWalk.acceptableText(file.text) else {
                hiddenNames.insert(folded)
                hiddenContent.insert(digest)
                return
            }
            names[folded, default: []].insert(id)
            content[digest, default: []].insert(id)
            if indexed[id] != nil {
                let path = Data(file.name.utf8)
                guard MemoryFolderWalk.validSavedName(file.name), saved[path] == nil else { throw MemoryCollection.changed }
                saved[path] = Saved(file: file, sequence: sequence, digest: digest)
            }
        }
        guard revisions.count == link.members.count, link.members.isEmpty || !saved.isEmpty else { throw MemoryCollection.changed }
    }

    func plan(_ folder: URL, walk: MemoryFolderWalk, link: MemoryCollectionLink,
              context: MemoryCollectionContext) throws -> MemoryCollection.Plan {
        typealias Row = MemoryCollection.Row
        typealias Issue = MemoryCollection.Issue
        var rows = [Row]()
        var skipped = walk.skipped
        var pending = saved
        let spelling = Dictionary(grouping: walk.files, by: { MemoryFolderWalk.folded($0.name) })
        let duplicates = Dictionary(grouping: walk.files, by: \.digest)
        let disk = Set(walk.files.map { Data($0.name.utf8) })
        for item in walk.files {
            try Task.checkCancellation()
            let path = Data(item.name.utf8)
            let folded = MemoryFolderWalk.folded(item.name)
            guard !hiddenNames.contains(folded), !hiddenContent.contains(item.digest) else {
                skipped += 1
                continue
            }
            let previous = pending.removeValue(forKey: path)
            let id = previous?.file.id ?? UUID()
            var issue: Issue?
            if (spelling[folded]?.count ?? 0) > 1 {
                issue = .name
            } else if names[folded]?.contains(where: { $0 != id }) == true {
                issue = saved.values.contains { MemoryFolderWalk.folded($0.file.name) == folded } ? .name : .occupied
            } else if previous?.digest != item.digest {
                if content[item.digest]?.contains(where: { $0 != id }) == true { issue = .saved }
                else if (duplicates[item.digest]?.count ?? 0) > 1 { issue = .duplicate }
            }
            let status: MemoryCollection.Status = issue != nil ? .ambiguous :
                previous == nil ? .new : previous?.digest == item.digest ? .same : .changed
            rows.append(Row(id: id, name: item.name, status: status, issue: issue,
                            saved: previous?.file.text, incoming: item.text, sequence: previous?.sequence, stamp: item.stamp))
        }
        for (path, old) in pending {
            let name = old.file.name
            let folded = MemoryFolderWalk.folded(name)
            guard !hiddenNames.contains(folded) else { continue }
            let collision = spelling[folded] != nil && !disk.contains(path)
            let missing = !disk.contains(path) && walk.canReportMissing(name)
            rows.append(Row(id: old.file.id, name: name, status: collision ? .ambiguous : (missing ? .missing : .unchecked),
                            issue: collision ? .name : (missing ? .missing : .unchecked),
                            saved: old.file.text, incoming: nil, sequence: old.sequence, stamp: nil))
        }
        let order = Dictionary(uniqueKeysWithValues: MemoryCollection.Status.allCases.enumerated().map { ($1, $0) })
        rows.sort {
            if $0.status != $1.status { return order[$0.status, default: 0] < order[$1.status, default: 0] }
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) : comparison == .orderedAscending
        }
        return .init(id: UUID(), name: walk.name, projectName: context.project?.name, rows: rows, skipped: skipped,
                     limited: walk.limited, unavailable: walk.unavailable, folder: folder, diskRevision: walk.revision,
                     workspace: context.snapshot, link: link, storedBytes: storedBytes, savedRevisions: revisions)
    }
}
