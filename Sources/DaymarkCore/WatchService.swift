import Foundation

public struct WatchService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    private var changed: DaymarkError {
        DaymarkError("This source changed in another window. Reopen it before making a change.")
    }

    private var damaged: DaymarkError {
        DaymarkError("A saved version is missing or changed. Restore a workspace backup or remove this watch and start again.")
    }

    private func current(_ expected: WatchEntry) throws -> WatchEntry {
        guard let record = try database.get(WatchEntry.self, id: expected.id),
              record == expected, !record.versions.isEmpty else { throw changed }
        return record
    }

    func snapshot(_ entry: WatchEntry, at index: Int) throws -> WatchCopy {
        guard entry.versions.indices.contains(index) else { throw damaged }
        let version = entry.versions[index]
        guard let copy = try database.get(WatchCopy.self, id: version.id),
              copy.entryID == entry.id, copy.capture.noteID == entry.noteID,
              copy.previousID == (index > 0 ? entry.versions[index - 1].id : nil),
              copy.changes.count == version.count, try copy.checksum() == version.checksum else { throw damaged }
        try copy.capture.check()
        return copy
    }

    /// Compute the comparison outside the write transaction. A preview has no
    /// persistence side effects, even when the candidate is a duplicate.
    public func prepare(_ input: WatchInput, for source: WatchEntry? = nil) throws -> WatchPreview {
        let policy = try WatchPolicy.read(database)
        let existing = try source.map(current)
        guard (existing?.versions.count ?? 0) < WatchEntry.versionLimit else {
            throw DaymarkError("This watch already holds 24 versions. Keep it as history and start a new watch.")
        }
        let capture: WatchCapture
        switch input {
        case .file(let file):
            guard existing?.noteID == nil else { throw changed }
            capture = try WatchCapture.read(file)
        case .library(let id):
            guard existing == nil || existing?.noteID == id,
                  let note = try policy.source(id, in: database) else { throw changed }
            capture = try WatchCapture(note: note)
        }
        let lines = try WatchLine.read(capture.body)
        let before = try existing.map { try snapshot($0, at: $0.versions.count - 1).capture }
        let priorLines = try before.map { try WatchLine.read($0.body) } ?? []
        var changes: [WatchChange] = []
        if let before {
            if capture.noteID != nil && !before.title.utf8.elementsEqual(capture.title.utf8) {
                changes.append(.init(.title))
            }
            if capture.addressHash != before.addressHash { changes.append(.init(.address)) }
            if capture.bodyHash != before.bodyHash {
                changes += try WatchDiff.compare(priorLines, lines)
            }
        }
        let copy = WatchCopy(id: UUID(), entryID: existing?.id ?? UUID(), previousID: existing?.versions.last?.id,
                             capture: capture, changes: changes)
        var noCommonLines = false
        if capture.noteID == nil, priorLines.count >= 3, lines.count >= 3 {
            let known = Set(priorLines.filter { !$0.text.allSatisfy(\.isWhitespace) }.map { Data($0.text.utf8) })
            noCommonLines = !known.isEmpty && !lines.contains { known.contains(Data($0.text.utf8)) }
        }
        return WatchPreview(existing: existing, copy: copy, previous: before, beforeLines: priorLines,
                            afterLines: lines, noCommonLines: noCommonLines, input: input)
    }

    @discardableResult
    public func capture(_ preview: WatchPreview, now: Date = Date()) throws -> WatchEntry {
        guard !preview.identical else { throw DaymarkError("The selected text is unchanged. No new copy was saved.") }
        let copy = preview.copy
        if case .file(let url) = preview.input {
            let fresh = try WatchCapture.read(url)
            guard fresh.bodyHash == copy.capture.bodyHash else {
                throw DaymarkError("The file changed after preview. Select it again to see the new text.")
            }
        }
        let version = WatchVersion(id: copy.id, checksum: try copy.checksum(),
                                   date: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)),
                                   count: copy.changes.count, decisions: [:])
        try Task.checkCancellation()
        return try database.transaction {
            let policy = try WatchPolicy.read(database)
            if let note = try policy.source(copy.capture.noteID, in: database) {
                guard try RecallCitation.version(note) == copy.capture.noteRevision else {
                    throw DaymarkError("The Library note changed after preview. Compare it again before saving.")
                }
            }
            guard try database.get(WatchCopy.self, id: copy.id) == nil else { throw changed }
            var result: WatchEntry
            if let existing = preview.existing {
                result = try current(existing)
                _ = try snapshot(result, at: result.versions.count - 1)
            } else {
                guard try database.get(WatchEntry.self, id: copy.entryID) == nil else { throw changed }
                result = WatchEntry(id: copy.entryID, revision: UUID(), noteID: copy.capture.noteID,
                                    fileName: copy.capture.noteID == nil ? copy.capture.title : nil,
                                    taskIDs: [], versions: [])
            }
            result.versions.append(version)
            result.revision = UUID()
            try database.save(copy)
            try database.save(result)
            return result
        }
    }

    public func open(_ expected: WatchEntry, version id: UUID? = nil) throws -> WatchSession {
        let policy = try WatchPolicy.read(database)
        let entry = try current(expected)
        let note = try policy.source(entry.noteID, in: database)
        let target = id ?? entry.nextVersion?.id
        guard let position = entry.versions.firstIndex(where: { $0.id == target }) else { throw changed }
        let saved = try snapshot(entry, at: position)
        let prior = position > 0 ? try snapshot(entry, at: position - 1) : nil
        let earlier = prior?.capture
        let oldLines = try earlier.map { try WatchLine.read($0.body) } ?? []
        let newLines = try WatchLine.read(saved.capture.body)
        for item in saved.changes {
            guard item.left.map(oldLines.indices.contains) != false,
                  item.right.map(newLines.indices.contains) != false,
                  item.endings?.allSatisfy({ oldLines.indices.contains($0.left) && newLines.indices.contains($0.right) }) != false
            else { throw damaged }
        }
        var drifted = false
        if let note {
            let latest = position == entry.versions.count - 1 ? saved : try snapshot(entry, at: entry.versions.count - 1)
            drifted = latest.capture.bibliographyHash != ResearchBibliography.fingerprint(note)
        }
        return WatchSession(entry: entry, position: position, before: earlier, after: saved.capture,
                            oldLines: oldLines, newLines: newLines, changes: saved.changes,
                            drifted: drifted, observedRevision: try note.map(RecallCitation.version),
                            previousChanges: prior?.changes ?? [])
    }

    /// A task is authored independently. Only a UUID is linked from the change.
    /// No title, source, quote or comment is prefilled from a private snapshot.
    /// Reopening keeps the link and will never delete or recreate existing work.
    @discardableResult
    public func review(_ session: WatchSession, change index: Int, reviewed: Bool,
                       task draft: WatchTaskDraft? = nil) throws -> WatchEntry {
        try database.transaction {
            let policy = try WatchPolicy.read(database)
            var entry = try current(session.entry)
            guard session.changes.indices.contains(index), session.version.count > index else { throw changed }
            if let note = try policy.source(entry.noteID, in: database) {
                guard !session.requiresComparison, try RecallCitation.version(note) == session.observedRevision else {
                    throw DaymarkError("The Library note changed. Reopen it and compare the latest text before reviewing.")
                }
            }
            _ = try snapshot(entry, at: session.position)
            if session.position > 0 { _ = try snapshot(entry, at: session.position - 1) }
            var taskID = session.version.decisions[index]?.taskID
            if let draft {
                guard reviewed, !policy.disabled.contains("tasks") else {
                    throw DaymarkError("Turn on Tasks in Settings to create follow-up work.")
                }
                if let taskID, try database.get(WorkItem.self, id: taskID) != nil {
                    throw DaymarkError("This change already has a follow-up task.")
                }
                let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty, title.count <= 200, title.utf8.count <= 1_024,
                      !title.contains(where: \.isNewline), MemoryScreen.allowed(title) else {
                    throw DaymarkError("Write a task title of up to 200 characters without credentials.")
                }
                if let id = draft.projectID {
                    guard let project = try database.get(Project.self, id: id), policy.project(project) else {
                        throw DaymarkError("That project is unavailable. Pick another project or leave it unassigned.")
                    }
                }
                var task = WorkItem(title: title)
                task.day = draft.day
                task.projectID = draft.projectID
                try database.storeTask(task)
                taskID = task.id
            }
            let review = WatchReview(reviewed: reviewed, taskID: taskID)
            entry.versions[session.position].decisions[index] = reviewed || taskID != nil ? review : nil
            entry.revision = UUID()
            try database.save(entry)
            return entry
        }
    }

    /// An explicit task reference can name the whole source or one exact
    /// line. Link a line only when its displayed snapshot is still current.
    @discardableResult
    public func link(_ expected: WatchEntry, task id: UUID, linked: Bool,
                     line: WatchTaskAnchor? = nil) throws -> WatchEntry {
        try database.transaction {
            let policy = try WatchPolicy.read(database)
            var entry = try current(expected)
            let note = try policy.source(entry.noteID, in: database)
            var anchors = entry.taskAnchors ?? [:]
            guard !policy.disabled.contains("tasks") else { throw DaymarkError("Turn on Tasks in Settings first.") }
            if linked {
                guard entry.taskIDs.count < WatchEntry.linkLimit, !entry.taskIDs.contains(id),
                      let task = try database.get(WorkItem.self, id: id), policy.task(task) else {
                    throw DaymarkError("Pick an available task. Each source can link to 24 distinct tasks.")
                }
                if let line {
                    let copy = try snapshot(entry, at: entry.versions.count - 1)
                    if let note, ResearchBibliography.fingerprint(note) != copy.capture.bibliographyHash {
                        throw DaymarkError("Compare the latest Library text before linking a line.")
                    }
                    let lines = try WatchLine.read(copy.capture.body)
                    guard line.versionID == copy.id, line.number > 0, line.number <= lines.count,
                          WatchTaskAnchor.supports(lines[line.number - 1]) else {
                        throw DaymarkError("Choose a nonblank line of up to 1,200 characters in the latest saved copy.")
                    }
                    anchors[id] = line
                }
                entry.taskIDs.append(id)
            } else {
                entry.taskIDs.removeAll { $0 == id }
                anchors.removeValue(forKey: id)
            }
            entry.taskAnchors = anchors.isEmpty ? nil : anchors
            entry.revision = UUID()
            try database.save(entry)
            return entry
        }
    }

    /// Deliberately permit removal after the source was deleted or excluded.
    /// Delete only copies owned by this watch, never the original or linked work.
    public func remove(_ expected: WatchEntry) throws {
        try database.transaction {
            _ = try WatchPolicy.read(database)
            let entry = try current(expected)
            for version in entry.versions {
                if let copy = try database.get(WatchCopy.self, id: version.id), copy.entryID == entry.id {
                    try database.delete(WatchCopy.self, id: version.id)
                }
            }
            try database.delete(WatchEntry.self, id: entry.id)
        }
    }
}
