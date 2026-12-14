import Foundation

/// Computed on demand from explicit UUID references in the current workspace.
/// These labels, quotes and destinations are never written back to a watch.
public struct WatchReference: Sendable, Identifiable, Equatable {
    public enum Destination: String, Sendable {
        case task, decision, note, question, manuscript, card
    }
    public enum Evidence: String, Sendable {
        case linked, previous, current, otherVersion
        case absent, absentRepeated, shifted, preserved, repeated, unverified, currentQuote

        public var label: String {
            switch self {
            case .linked: return "Whole source"
            case .previous: return "Cites earlier version"
            case .current: return "Cites selected version"
            case .otherVersion: return "Different version"
            case .absent: return "Quote no longer found"
            case .absentRepeated: return "All copies removed"
            case .shifted: return "Quote shifted"
            case .preserved: return "Quote still present"
            case .repeated: return "Repeated quote"
            case .unverified: return "Check original quote"
            case .currentQuote: return "Quote in selected version"
            }
        }

        public var isPassage: Bool {
            switch self {
            case .linked, .previous, .current, .otherVersion: return false
            default: return true
            }
        }
    }

    public let id: String
    public let destination: Destination
    public let target: UUID
    public let referenceID: UUID?
    public let title: String
    public let evidence: Evidence
    public let quote: String?
    public let oldLine: Int?
    public let newLine: Int?
    public let indices: Set<Int>
    public let pinned: Bool
    public let lineVersion: Int?

    init(_ destination: Destination, _ id: UUID, _ title: String, evidence: Evidence = .linked,
         reference: UUID? = nil, quote: String? = nil, oldLine: Int? = nil, newLine: Int? = nil,
         indices: Set<Int> = [], pinned: Bool = false, lineVersion: Int? = nil) {
        self.id = destination.rawValue + id.uuidString + (reference?.uuidString ?? "")
        self.destination = destination
        self.target = id
        self.referenceID = reference
        self.title = title
        self.evidence = evidence
        self.quote = quote
        self.oldLine = oldLine
        self.newLine = newLine
        self.indices = indices
        self.pinned = pinned
        self.lineVersion = lineVersion
    }
}

public struct WatchReferences: Sendable {
    public let items: [WatchReference]
    public let limited: Bool
    /// Unavailable user-added links can be removed without revealing details.
    public let unavailablePins: [UUID]
}

private struct WatchAnchors {
    let session: WatchSession
    let field: RecallCitation.Field
    let text: String
    let start: Int
    let version: String?
    let highlight: ResearchHighlight?

    // Writing and Rehearsal pin the entire note revision. Research pins
    // a UTF-16 position before leading whitespace, plus title and source URL.
    private func verified(_ source: WatchCapture?) -> NSRange? {
        guard let source else { return nil }
        let value = field == .body ? source.body : source.title
        guard (0..<value.utf16.count).contains(start), !text.isEmpty,
              text.utf16.count <= 4_800,
              let index = Range(NSRange(location: start, length: 0), in: value)?.lowerBound else { return nil }
        var location = start
        if let highlight {
            let address = WatchCapture.hash(Data((highlight.sourceURL ?? "").utf8))
            guard highlight.sourceTitle.utf8.elementsEqual(source.title.utf8),
                  address == source.addressHash else { return nil }
            location += value[index...].prefix(while: \.isWhitespace).utf16.count
        } else if version == nil || version != source.noteRevision { return nil }
        let range = NSRange(location: location, length: text.utf16.count)
        guard location <= value.utf16.count - range.length, let exact = Range(range, in: value),
              value[exact].utf8.elementsEqual(text.utf8) else { return nil }
        return range
    }

    /// Search in both directions so that overlapping duplicates count too.
    /// Never assume that the first matching occurrence is the same passage.
    private func occurrence(in source: WatchCapture) -> (only: NSRange?, repeated: Bool) {
        let value = field == .body ? source.body : source.title
        guard let first = value.range(of: text, options: .literal),
              let last = value.range(of: text, options: [.literal, .backwards]),
              value[first].utf8.elementsEqual(text.utf8) else { return (nil, false) }
        if first != last { return (nil, true) }
        let range = NSRange(first, in: value)
        return (Range(range, in: value) == nil ? nil : range, false)
    }

    func link(_ destination: WatchReference.Destination, id: UUID,
              title: String, reference: UUID) -> WatchReference {
        let old = verified(session.before)
        let new = verified(session.after)
        guard old != nil || new != nil else {
            // The saved quote might contain data removed before our baseline.
            // Only expose the owner and an invitation to inspect it there.
            return WatchReference(destination, id, title, evidence: .unverified, reference: reference)
        }
        var evidence = WatchReference.Evidence.currentQuote
        var found = new
        if let old, let before = session.before {
            let match = occurrence(in: session.after)
            found = match.only
            let wasRepeated = occurrence(in: before).repeated
            if wasRepeated && !match.repeated && match.only == nil {
                evidence = .absentRepeated
            } else if match.repeated || wasRepeated {
                evidence = .repeated
                found = nil
            } else if let found {
                evidence = found == old ? .preserved : .shifted
            } else { evidence = .absent }
        } else if occurrence(in: session.after).repeated { evidence = .repeated }

        func overlaps(_ index: Int?, _ lines: [WatchLine], _ range: NSRange?) -> Bool {
            guard field == .body, let index, let range else { return false }
            return NSIntersectionRange(lines[index].range, range).length > 0
        }
        func line(_ lines: [WatchLine], _ range: NSRange?) -> Int? {
            guard field == .body, let range else { return nil }
            return lines.first { NSLocationInRange(range.location, $0.range) }?.number
        }
        var indices = Set<Int>()
        for (index, change) in session.changes.enumerated() {
            if change.kind == .title && field == .title ||
                overlaps(change.left, session.oldLines, old) || overlaps(change.right, session.newLines, found) ||
                change.endings?.contains(where: {
                    overlaps($0.left, session.oldLines, old) || overlaps($0.right, session.newLines, found)
                }) == true { indices.insert(index) }
        }
        return WatchReference(destination, id, title, evidence: evidence, reference: reference, quote: text,
                              oldLine: line(session.oldLines, old), newLine: line(session.newLines, found), indices: indices)
    }
}

extension WatchService {
    /// Rebuild only while inspecting an explicitly selected comparison.
    /// Limit the number of full-document quote probes per request.
    public func references(_ session: WatchSession) throws -> WatchReferences {
        let generation = database.version
        let policy = try WatchPolicy.read(database)
        let entry = session.entry
        let changed = DaymarkError("References changed. Reopen this comparison to check its links.")
        guard try database.get(WatchEntry.self, id: entry.id) == entry else { throw changed }
        let note = try policy.source(entry.noteID, in: database)
        guard try note.map(RecallCitation.version) == session.observedRevision else { throw changed }
        let tasks = policy.disabled.contains("tasks") ? [] : try database.all(WorkItem.self).filter(policy.task)
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var items = [WatchReference]()
        var seen = Set<String>()
        var limited = false
        var unavailable = [UUID]()
        func room() -> Bool {
            if items.count < 200 { return true }
            limited = true
            return false
        }
        func add(_ link: WatchReference) {
            if room(), seen.insert(link.id).inserted { items.append(link) }
        }
        func citation(_ actual: String?, previous: String?, selected: String?) -> WatchReference.Evidence {
            guard let actual else { return .linked }
            return actual == previous ? .previous : (actual == selected ? .current : .otherVersion)
        }
        if !policy.disabled.contains("tasks") {
            let linked = try taskReferences(session, tasks: byID)
            for link in linked.items { add(link) }
            unavailable = entry.taskIDs.filter { byID[$0] == nil }
            limited = linked.limited
        }
        if let note {
            if let id = note.taskID, let task = byID[id] { add(.init(.task, id, task.title)) }
            // Preserve Library’s ambiguity rules, even when a same-named
            // sibling is private. Never select an owner by proximity or topic.
            let notes = try database.all(Note.self)
            let sourceKey = LibraryIndex.key(note.title)
            let unique = !sourceKey.isEmpty && !notes.contains { $0.id != note.id && LibraryIndex.key($0.title) == sourceKey }
            for document in notes where document.id != note.id {
                try Task.checkCancellation()
                guard room() else { break }
                guard policy.readable(document, assigned: document.taskID.flatMap { byID[$0] }, permitDecision: true)
                else { continue }
                if let source = document.decision?.sources.first(where: { $0.id == note.id }) {
                    let proof = citation(source.fingerprint, previous: session.before?.decisionHash, selected: session.after.decisionHash)
                    add(.init(.decision, document.id, document.title, evidence: proof))
                    continue
                }
                var linked = document.links.contains(note.id)
                if !linked, unique || document.referenceChoices?.values.contains(note.id) == true {
                    WrittenLink.scan(document.body) { match in
                        if let choice = document.referenceChoices?[match.key] {
                            if choice == note.id { linked = true }
                        } else if unique && match.key == sourceKey { linked = true }
                    }
                }
                if linked {
                    add(.init(document.decision == nil ? .note : .decision, document.id, document.title))
                }
            }
            if !policy.disabled.contains("research") && room() {
                for question in try database.all(ResearchQuestion.self) {
                    try Task.checkCancellation()
                    guard room() else { break }
                    guard policy.allows(question, "research"), MemoryScreen.allowed(question.title),
                          question.taskID.map({ byID[$0] != nil }) != false else { continue }
                    var recorded: ResearchBibliography.Entry?
                    if let answer = question.synthesisID, !policy.excluded.contains(.init(kind: Note.kind, id: answer)),
                       let bibliography = question.bibliography, bibliography.valid(for: answer),
                       let owner = try database.get(Note.self, id: answer),
                       MemoryScreen.allowed(owner.tags), bibliography.originalText(in: owner) != nil {
                        recorded = bibliography.sources.first { $0.id == note.id }
                    }
                    if recorded != nil || question.sourceIDs.contains(note.id) {
                        let evidence = citation(recorded?.signature, previous: session.before?.bibliographyHash,
                                                selected: session.after.bibliographyHash)
                        add(.init(.question, question.id, question.title, evidence: evidence))
                    }
                    for h in question.highlights where h.sourceID == note.id {
                        try Task.checkCancellation()
                        guard room() else { break }
                        let check = WatchAnchors(session: session, field: .body, text: h.quote,
                                                 start: h.location, version: nil, highlight: h)
                        add(check.link(.question, id: question.id, title: question.title, reference: h.id))
                    }
                }
            }
            func addPassage(_ passage: RehearsalPassage, to destination: WatchReference.Destination,
                            id: UUID, title: String, reference: UUID) {
                guard MemoryScreen.allowed(title) else { return }
                let anchor = WatchAnchors(session: session, field: passage.field, text: passage.quote,
                                          start: passage.range.location, version: passage.version, highlight: nil)
                add(anchor.link(destination, id: id, title: title, reference: reference))
            }
            if !policy.disabled.contains("writing") && room() {
                for book in try database.all(Manuscript.self) where policy.allows(book, "writing") {
                    guard room() else { break }
                    for source in book.draft.sources where source.passage.noteID == note.id {
                        try Task.checkCancellation()
                        guard room() else { break }
                        addPassage(source.passage, to: .manuscript, id: book.id,
                                   title: book.draft.title, reference: source.id)
                    }
                }
            }
            if !policy.disabled.contains("rehearsal") && room() {
                for card in try database.all(RehearsalCard.self) where policy.allows(card, "rehearsal") {
                    try Task.checkCancellation()
                    guard room() else { break }
                    if let passage = card.prompt.passage, passage.noteID == note.id {
                        addPassage(passage, to: .card, id: card.id, title: card.prompt.front, reference: card.id)
                    }
                }
            }
        }
        guard generation == database.version else { throw changed }
        return WatchReferences(items: items, limited: limited, unavailablePins: unavailable)
    }
}
