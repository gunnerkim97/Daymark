import Foundation

/// Match literal phrases without translating them into an expression language.
/// NSString reports offsets in the original text, including for folded matches.
struct RecallQuery: Sendable {
    let terms: [String]
    let tags: [String]
    let phrase: String

    init(_ raw: String) throws {
        guard raw.utf16.count <= 240 else { throw DaymarkError("Use a shorter search of up to 240 characters.") }
        var terms = [String](), tags = [String](), value = ""
        var closing: Character?
        func add(quoted: Bool) {
            defer { value = "" }
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            if !quoted && cleaned.hasPrefix("#") && cleaned.count > 1 {
                let tag = String(cleaned.dropFirst()).lowercased()
                if !tags.contains(tag) { tags.append(tag) }
            } else if !terms.contains(cleaned) { terms.append(cleaned) }
        }
        for character in raw {
            if let end = closing {
                if character == end {
                    add(quoted: true)
                    closing = nil
                } else if character.isNewline {
                    throw DaymarkError("Keep each quoted phrase on one line.")
                } else { value.append(character) }
            } else if character == "\"" || character == "“" {
                add(quoted: false)
                closing = character == "\"" ? "\"" : "”"
            } else if character.isWhitespace {
                add(quoted: false)
            } else { value.append(character) }
        }
        guard closing == nil else { throw DaymarkError("Add the closing quote to search for that phrase.") }
        add(quoted: false)
        guard !terms.isEmpty || !tags.isEmpty else { throw DaymarkError("Enter a word, a quoted phrase or a #tag.") }
        guard terms.count + tags.count <= 12 else { throw DaymarkError("Use up to 12 words, phrases or tags.") }
        self.terms = terms
        self.tags = tags
        self.phrase = terms.joined(separator: " ")
    }

    func accepts(_ note: Note) -> Bool {
        tags.allSatisfy { tag in note.tags.contains { $0.lowercased().hasPrefix(tag) } }
    }

    private static let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    func first(_ term: String, in text: NSString, within range: NSRange) -> NSRange? {
        guard range.length > 0 else { return nil }
        let match = text.range(of: term, options: Self.options, range: range)
        guard match.location != NSNotFound, match.length > 0 else { return nil }
        let expanded = text.rangeOfComposedCharacterSequences(for: match)
        return expanded.location >= range.location && NSMaxRange(expanded) <= NSMaxRange(range) ? expanded : nil
    }

    func highlights(in source: String) -> [RecallRange] {
        let text = source as NSString
        var results = [NSRange]()
        let tokens = terms.count > 1 ? [phrase] + terms : terms
        for term in tokens {
            var start = 0
            while start < text.length, let found = first(term, in: text, within: NSRange(location: start, length: text.length - start)) {
                results.append(found)
                start = NSMaxRange(found)
            }
        }
        results.sort { $0.location < $1.location }
        var merged = [NSRange]()
        for range in results {
            if let last = merged.last, NSMaxRange(last) >= range.location {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else { merged.append(range) }
        }
        return merged.map(RecallRange.init)
    }

    /// Find a narrow span containing every required term. Advancing the
    /// earliest occurrence prevents a distant first hit from hiding a later,
    /// tightly grouped match on a very long line.
    private func cluster(_ terms: [String], in text: NSString, within range: NSRange) throws -> NSRange? {
        guard !terms.isEmpty else { return nil }
        var positions = terms.compactMap { first($0, in: text, within: range) }
        guard positions.count == terms.count else { return nil }
        while let index = positions.indices.min(by: { positions[$0].location < positions[$1].location }) {
            try Task.checkCancellation()
            let earliest = positions[index]
            let end = positions.map { NSMaxRange($0) }.max() ?? 0
            let length = end - earliest.location
            if length <= 300 { return NSRange(location: earliest.location, length: length) }
            let start = max(NSMaxRange(earliest), end - 300)
            guard start < NSMaxRange(range),
                  let next = first(terms[index], in: text, within: NSRange(location: start, length: NSMaxRange(range) - start))
            else { return nil }
            positions[index] = next
        }
        return nil
    }

    /// Expand by a little more text after the hit than before it. Keep spans
    /// on a single authored line. Elisions are display-only.
    private func excerpt(_ match: NSRange, in text: NSString, line: NSRange) -> NSRange? {
        let width = max(260, match.length + 44)
        let end = NSMaxRange(line)
        let start = max(line.location, min(end - width, match.location - (width - match.length) / 3))
        let proposed = NSRange(location: start, length: min(width, end - start))
        let composed = text.rangeOfComposedCharacterSequences(for: proposed)
        guard composed.length <= RecallCitation.maximumLength else { return nil }
        let whitespace = CharacterSet.whitespacesAndNewlines.inverted
        let first = text.rangeOfCharacter(from: whitespace, options: [], range: composed)
        let last = text.rangeOfCharacter(from: whitespace, options: .backwards, range: composed)
        guard first.location != NSNotFound, last.location != NSNotFound else { return nil }
        let trimmed = text.rangeOfComposedCharacterSequences(for:
            NSRange(location: first.location, length: NSMaxRange(last) - first.location))
        guard trimmed.length <= RecallCitation.maximumLength,
              text.rangeOfCharacter(from: .newlines, options: [], range: trimmed).location == NSNotFound else { return nil }
        return trimmed
    }

    func candidates(_ note: Note, maximum: Int) throws -> (hits: [RecallCandidate], clipped: Bool) {
        let title = note.title as NSString
        let titleRange = NSRange(location: 0, length: title.length)
        let missing = terms.filter { first($0, in: title, within: titleRange) == nil }
        let body = note.body as NSString
        if terms.isEmpty {
            return (try initialPassage(note, kind: .tag).map { [$0] } ?? [], false)
        }
        // Avoid processing every line in an irrelevant document.
        if !missing.isEmpty && missing.contains(where: {
            first($0, in: body, within: NSRange(location: 0, length: body.length)) == nil
        }) { return ([], false) }

        var results = [RecallCandidate]()
        var clipped = false
        func keep(_ hit: RecallCandidate) {
            if results.count == maximum {
                clipped = true
                if let last = results.last, !RecallCandidate.better(hit, last) { return }
                results.removeLast()
            }
            let insertion = results.firstIndex { RecallCandidate.better(hit, $0) } ?? results.count
            results.insert(hit, at: insertion)
        }

        let titleBonus = missing.isEmpty ? 100 : 0
        var cursor = 0
        while cursor < body.length {
            try Task.checkCancellation()
            var end = 0, contentsEnd = 0
            body.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
            let line = NSRange(location: cursor, length: contentsEnd - cursor)
            cursor = max(cursor + 1, end)
            var range = line
            while range.length > 0 {
                try Task.checkCancellation()
                let hit: NSRange, kind: RecallHit.Kind, base: Int
                if let exact = first(phrase, in: body, within: range), exact.length <= 300 {
                    hit = exact
                    kind = .phrase
                    base = 900
                } else if let all = try cluster(terms, in: body, within: range) {
                    hit = all
                    kind = .terms
                    base = 620
                } else if !missing.isEmpty && missing.count < terms.count,
                          let partial = try cluster(missing, in: body, within: range) {
                    hit = partial
                    kind = .titleAndText
                    base = 330
                } else { break }
                guard let selected = excerpt(hit, in: body, line: line) else { break }
                keep(RecallCandidate(note: note, field: .body, range: selected, kind: kind,
                                     score: base + titleBonus - min(95, hit.length / 3)))
                let start = NSMaxRange(selected)
                guard start < contentsEnd else { break }
                // A repeated match on one long line should not monopolize the results.
                if kind == .phrase && results.count == maximum && results.last?.kind == .phrase {
                    clipped = clipped || first(phrase, in: body, within: NSRange(location: start, length: contentsEnd - start)) != nil
                    break
                }
                range = NSRange(location: start, length: contentsEnd - start)
            }
        }
        if results.isEmpty && missing.isEmpty, let hit = try cluster(terms, in: title, within: titleRange),
           let selected = excerpt(hit, in: title, line: titleRange) {
            keep(RecallCandidate(note: note, field: .title, range: selected, kind: .title, score: 420))
        }
        return (results, clipped)
    }

    func initialPassage(_ note: Note, kind: RecallHit.Kind) throws -> RecallCandidate? {
        for field in [RecallCitation.Field.body, .title] {
            let text = (field == .body ? note.body : note.title) as NSString
            let start = text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted)
            guard start.location != NSNotFound else { continue }
            var end = 0
            text.getLineStart(nil, end: nil, contentsEnd: &end, for: start)
            let line = NSRange(location: start.location, length: end - start.location)
            if let selected = excerpt(start, in: text, line: line) {
                return RecallCandidate(note: note, field: field, range: selected, kind: kind, score: 0)
            }
        }
        return nil
    }
}
