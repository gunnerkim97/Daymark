import Foundation

/// Exact whole-line anchors also work on plain files without a Library record.
/// Only one verified occurrence can be carried across an intermediate version.
/// An anchor is never rewritten to point at its suggested new location.
private struct WatchLineIndex {
    let lines: [WatchLine]
    let occurrences: [Data: [Int]]

    init(_ lines: [WatchLine]) {
        self.lines = lines
        occurrences = Dictionary(grouping: lines, by: { Data($0.text.utf8) }).mapValues { $0.map(\.number) }
    }
}

private struct WatchTaskEvidence {
    let session: WatchSession
    let before: WatchLineIndex
    let after: WatchLineIndex

    init(_ session: WatchSession) {
        self.session = session
        before = WatchLineIndex(session.oldLines)
        after = WatchLineIndex(session.newLines)
    }

    func reference(_ task: WorkItem, in origin: WatchLineIndex,
                   position: Int, number: Int, pinned: Bool) -> WatchReference {
        let version = session.entry.versions[position]
        func result(_ status: WatchReference.Evidence, quote: String? = nil,
                    old: Int? = nil, new: Int? = nil) -> WatchReference {
            let indices = session.changes.indices.filter { index in
                let change = session.changes[index]
                if let old, change.left == old - 1 { return true }
                if let new, change.right == new - 1 { return true }
                return change.endings?.contains { $0.left + 1 == old || $0.right + 1 == new } == true
            }
            return WatchReference(.task, task.id, task.title, evidence: status,
                                  reference: version.id, quote: quote, oldLine: old, newLine: new,
                                  indices: Set(indices), pinned: pinned, lineVersion: position + 1)
        }
        guard number > 0, number <= origin.lines.count, WatchTaskAnchor.supports(origin.lines[number - 1])
        else { return result(.unverified) }
        let text = origin.lines[number - 1].text
        let bytes = Data(text.utf8)
        let previous = before.occurrences[bytes] ?? []
        let next = after.occurrences[bytes] ?? []
        if position == session.position {
            return result(next.count > 1 ? .repeated : .currentQuote, quote: text, new: number)
        }
        let direct = position + 1 == session.position
        let originalRepeated = (origin.occurrences[bytes]?.count ?? 0) > 1
        guard direct || (previous.count == 1 && !originalRepeated) else {
            if !previous.isEmpty { return result(.repeated, quote: text) }
            return result(.unverified)
        }
        let old = direct ? number : previous[0]
        if next.isEmpty { return result(previous.count > 1 ? .absentRepeated : .absent, quote: text, old: old) }
        if previous.count > 1 || next.count > 1 { return result(.repeated, quote: text, old: old) }
        return result(old == next[0] ? .preserved : .shifted, quote: text, old: old, new: next[0])
    }
}

extension WatchService {
    func taskReferences(_ session: WatchSession, tasks: [UUID: WorkItem]) throws -> (items: [WatchReference], limited: Bool) {
        let entry = session.entry
        let prior = session.position - 1
        let hasWork = prior >= 0 && entry.versions[prior].decisions.values.contains { $0.taskID != nil }
        guard !entry.taskIDs.isEmpty || hasWork else { return ([], false) }
        let comparison = WatchTaskEvidence(session)
        var versions = [Int: WatchLineIndex]()
        var items = [WatchReference]()
        for id in entry.taskIDs {
            guard let task = tasks[id] else { continue }
            guard let link = entry.taskAnchors?[id] else {
                items.append(.init(.task, id, task.title, pinned: true))
                continue
            }
            guard let position = entry.versions.firstIndex(where: { $0.id == link.versionID }),
                  position <= session.position else { continue }
            let index: WatchLineIndex
            if position == prior { index = comparison.before }
            else if position == session.position { index = comparison.after }
            else if let cached = versions[position] { index = cached }
            else {
                let copy = try snapshot(entry, at: position)
                index = WatchLineIndex(try WatchLine.read(copy.capture.body))
                versions[position] = index
            }
            items.append(comparison.reference(task, in: index, position: position, number: link.number, pinned: true))
        }
        // Follow-up work explicitly created on the preceding change is also
        // worth checking when that line changes again in the next revision.
        if hasWork {
            let decisions = entry.versions[prior].decisions
            for i in decisions.keys.sorted() {
                try Task.checkCancellation()
                guard let id = decisions[i]?.taskID, let task = tasks[id], session.previousChanges.indices.contains(i),
                      !entry.taskIDs.contains(id) else { continue }
                let change = session.previousChanges[i]
                guard [.added, .edited, .moved].contains(change.kind), let right = change.right,
                      session.oldLines.indices.contains(right), WatchTaskAnchor.supports(session.oldLines[right])
                else { continue }
                guard items.count < 200 else { return (items, true) }
                items.append(comparison.reference(task, in: comparison.before, position: prior,
                                                  number: right + 1, pinned: false))
            }
        }
        return (items, false)
    }
}
