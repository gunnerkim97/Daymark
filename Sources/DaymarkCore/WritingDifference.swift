import Foundation

/// Always compare section identity, never a title or position. A moved
/// section keeps its history even if two chapters have the same name.
public struct WritingChange: Sendable, Identifiable {
    public let id = UUID()
    public let kind: String
    public let label: String
    public let before: String?
    public let after: String?
    public let sectionID: UUID?

    private init(_ kind: String, _ label: String, _ before: String?, _ after: String?, sectionID: UUID? = nil) {
        self.kind = kind
        self.label = label
        self.before = before
        self.after = after
        self.sectionID = sectionID
    }

    public static func compare(_ prior: ManuscriptDraft, _ next: ManuscriptDraft) -> [Self] {
        var changes = [Self]()
        if !prior.title.utf8.elementsEqual(next.title.utf8) {
            changes.append(Self("Title", "Manuscript", prior.title, next.title))
        }
        if prior.target != next.target {
            changes.append(Self("Word target", next.title, prior.target.map(String.init), next.target.map(String.init)))
        }
        for removed in prior.sections where next.section(removed.id) == nil {
            changes.append(Self("Removed", removed.title, removed.body, nil, sectionID: removed.id))
        }
        let oldOrder = prior.sections.map(\.id).filter { next.section($0) != nil }
        let newOrder = next.sections.map(\.id).filter { prior.section($0) != nil }
        if oldOrder != newOrder {
            func outline(_ draft: ManuscriptDraft) -> String {
                draft.sections.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n")
            }
            changes.append(Self("Order", "Outline", outline(prior), outline(next)))
        }
        for section in next.sections {
            guard let old = prior.section(section.id) else {
                changes.append(Self("Added", section.title, nil, section.body, sectionID: section.id))
                continue
            }
            if !old.title.utf8.elementsEqual(section.title.utf8) {
                changes.append(Self("Heading", section.title, old.title, section.title, sectionID: section.id))
            }
            if old.finished != section.finished {
                changes.append(Self("Status", section.title, old.finished ? "Ready" : "Draft",
                                    section.finished ? "Ready" : "Draft", sectionID: section.id))
            }
            if !old.body.utf8.elementsEqual(section.body.utf8) {
                changes += prose(old, replacement: section.body, title: section.title)
            }
        }
        func details(_ source: ManuscriptSource) -> String {
            let anchor = source.passage
            return "\(anchor.title)\n\(anchor.position)  (\(anchor.version.prefix(10)))\n\n\(anchor.quote)"
        }
        for source in prior.sources where !next.sources.contains(where: { $0.id == source.id }) {
            changes.append(Self("Unpinned", source.passage.title, details(source), nil))
        }
        for source in next.sources {
            let old = prior.sources.first { $0.id == source.id }
            if old != source {
                changes.append(Self(old == nil ? "Pinned" : "Replaced", source.passage.title, old.map(details), details(source)))
            }
        }
        return changes
    }

    /// Keep line endings, accents and whitespace byte-for-byte. Bound
    /// CollectionDifference's worst case on exceptionally long sections.
    public static func prose(_ original: ManuscriptSection, replacement: String, title: String? = nil) -> [Self] {
        let name = title ?? original.title
        if original.body.utf8.elementsEqual(replacement.utf8) { return [] }
        func lines(_ value: String) -> [Data] {
            var rows = [Data]()
            value.enumerateSubstrings(in: value.startIndex..., options: [.byLines, .substringNotRequired]) { _, _, bounds, _ in
                rows.append(Data(value[bounds].utf8))
            }
            return rows
        }
        let old = lines(original.body), new = lines(replacement)
        guard old.count + new.count <= 1200 else {
            return [Self("Text", name, original.body, replacement, sectionID: original.id)]
        }
        let delta = new.difference(from: old)
        var removed = Set<Int>(), added = Set<Int>()
        for change in delta {
            switch change {
            case .remove(let index, _, _): removed.insert(index)
            case .insert(let index, _, _): added.insert(index)
            }
        }
        var i = 0, j = 0, result = [Self]()
        while i < old.count || j < new.count {
            if !removed.contains(i), !added.contains(j) {
                i += 1
                j += 1
                continue
            }
            let oldStart = i, newStart = j
            while removed.contains(i) { i += 1 }
            while added.contains(j) { j += 1 }
            let a = i > oldStart ? String(decoding: old[oldStart..<i].joined(), as: UTF8.self) : nil
            let b = j > newStart ? String(decoding: new[newStart..<j].joined(), as: UTF8.self) : nil
            result.append(Self("Line \(newStart + 1)", name, a, b, sectionID: original.id))
        }
        return result
    }

    public struct Run: Equatable, Sendable {
        public let text: String
        public let changed: Bool
    }

    /// Avoid coloring a complete paragraph when an editor changed the
    /// opening words and added a separate sentence further down.
    public var runs: (before: [Run], after: [Run]) {
        func tokens(_ input: String) -> [Data] {
            var result = [Data](), word = ""
            for character in input {
                if character.isLetter || character.isNumber {
                    word.append(character)
                } else {
                    if !word.isEmpty { result.append(Data(word.utf8)); word = "" }
                    result.append(Data(character.utf8))
                }
                if result.count > 1000 { break }
            }
            if !word.isEmpty { result.append(Data(word.utf8)) }
            return result
        }
        let old = tokens(before ?? ""), new = tokens(after ?? "")
        guard old.count + new.count <= 1000 else {
            let edge = spans
            let start = Run(text: edge.prefix, changed: false), end = Run(text: edge.suffix, changed: false)
            return ([start, Run(text: edge.before, changed: true), end],
                    [start, Run(text: edge.after, changed: true), end])
        }
        var removed = Set<Int>(), added = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let index, _, _): removed.insert(index)
            case .insert(let index, _, _): added.insert(index)
            }
        }
        func combine(_ tokens: [Data], changed: Set<Int>) -> [Run] {
            var result = [Run](), value = "", marked = false
            for (index, token) in tokens.enumerated() {
                let next = changed.contains(index)
                if next != marked, !value.isEmpty {
                    result.append(Run(text: value, changed: marked))
                    value = ""
                }
                marked = next
                value += String(decoding: token, as: UTF8.self)
            }
            if !value.isEmpty { result.append(Run(text: value, changed: marked)) }
            return result
        }
        return (combine(old, changed: removed), combine(new, changed: added))
    }

    /// Highlight just the changed run within the selected passage.
    public var spans: (prefix: String, before: String, after: String, suffix: String) {
        var old = (before ?? "")[...], new = (after ?? "")[...]
        var prefix = "", suffix = ""
        while let a = old.first, let b = new.first, a.utf8.elementsEqual(b.utf8) {
            prefix.append(a)
            old.removeFirst()
            new.removeFirst()
        }
        while let a = old.last, let b = new.last, a.utf8.elementsEqual(b.utf8) {
            suffix.append(a)
            old.removeLast()
            new.removeLast()
        }
        return (prefix, String(old), String(new), String(suffix.reversed()))
    }
}
