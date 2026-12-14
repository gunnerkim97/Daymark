import Foundation

/// A conservative filter for common credentials. The allowlist and per-revision
/// approval govern access even when the text passes this screen.
enum MemoryScreen {
    private static let sensitive = try! NSRegularExpression(
        pattern: #"(?i)(?:-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:authorization|passwd|password|api[ _-]?key|client[ _-]?secret|refresh[ _-]?token)\s*["']?\s*[:=]|\b(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-)[A-Za-z0-9_\-]{12,}|\bBearer\s+[A-Za-z0-9_./+=-]{10,}|\bAKIA[A-Z0-9]{16}\b)"#)
    static func allowed(_ text: String) -> Bool {
        !text.utf8.contains(0) && sensitive.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
    }
    static func allowed(_ tags: [String]) -> Bool {
        tags.allSatisfy { !isPrivateTag(MemoryKey.normalize($0)) }
    }

    // Imported arrays keep their original spelling. Fold width before
    // treating a leading hash as the editor's optional tag prefix.
    static func isPrivateTag(_ normalized: String) -> Bool {
        switch normalized.drop(while: { $0 == "#" || $0.isWhitespace }) {
        case "private", "no-memory", "비공개": true
        default: false
        }
    }
}

private struct ParsedRelationship {
    let subject: String
    let predicate: String
    let object: String
    let negated: Bool
    let category: MemoryClass
    let uncertain: Bool

    static let delimiters: [(String, String, MemoryClass)] = [
        ("uses storage", "uses_storage", .semantic), ("stores data in", "uses_storage", .semantic),
        ("uses", "uses", .semantic), ("depends on", "depends_on", .semantic),
        ("works with", "works_with", .semantic), ("reports to", "reports_to", .semantic),
        ("is based in", "is_based_in", .semantic), ("is owned by", "has_owner", .semantic),
        ("requires version", "requires_version", .semantic), ("requires", "requires", .semantic),
        ("prefers", "prefers", .preference), ("prefer", "prefers", .preference),
        ("chose", "chose", .decision), ("decided to", "decided", .decision),
        ("replaces", "replaces", .decision), ("failed because", "failed_because", .negative),
        ("rejected", "rejected", .negative), ("plans to", "plans_to", .prospective),
        ("will", "intends", .prospective), ("is part of", "part_of", .semantic),
        ("is a", "is_a", .semantic), ("is an", "is_a", .semantic)
    ]
    static let english: NSRegularExpression = {
        let options = delimiters.map { NSRegularExpression.escapedPattern(for: $0.0) }.joined(separator: "|")
        return try! NSRegularExpression(pattern: #"(?i)^(.{1,100}?)\s+(?:(may|might|could|should|possibly|does not|did not|never)\s+)?("# + options + #"|use|depend on|require|choose|reject)\s+(.{1,400})$"#)
    }()
    static let korean = try! NSRegularExpression(pattern: #"^(.{1,80}?)(?:은|는|이|가)\s+(.{1,240}?)(?:을|를)\s+(사용|선호|선택|거부|대체)(하지 않|할 예정|할 수 있|했|한|합|함|하였|해|해왔).*$"#)
    static func parse(_ text: String) -> ParsedRelationship? {
        let phrase = MemoryKey.clean(text).trimmingCharacters(in: CharacterSet(charactersIn: ".。! *-#"))
        guard !phrase.isEmpty, !phrase.hasSuffix("?"), phrase.count <= 520 else { return nil }
        func collect(_ pattern: NSRegularExpression) -> [String]? {
            guard let match = pattern.firstMatch(in: phrase, range: NSRange(phrase.startIndex..., in: phrase)) else { return nil }
            return (1..<match.numberOfRanges).map { index in
                guard let range = Range(match.range(at: index), in: phrase) else { return "" }
                return String(phrase[range])
            }
        }
        if let pieces = collect(english) {
            let modality = pieces[1].lowercased()
            let verb = pieces[2].lowercased()
            let key = ["use":"uses", "depend on":"depends on", "require":"requires", "choose":"chose", "reject":"rejected"][verb] ?? verb
            let negative = ["does not", "did not", "never"].contains(modality)
            guard let rule = delimiters.first(where: { $0.0 == key }) else { return nil }
            let reason = pieces[3].range(of: " because ", options: [.caseInsensitive])
            let value = reason.map { String(pieces[3][..<$0.lowerBound]) } ?? pieces[3]
            return Self(subject: pieces[0], predicate: rule.1, object: value, negated: negative,
                        category: rule.2, uncertain: !modality.isEmpty && !negative)
        }
        if let pieces = collect(korean) {
            let rule: (String, MemoryClass) = switch pieces[2] {
            case "선호": ("prefers", .preference)
            case "선택": ("chose", .decision)
            case "거부": ("rejected", .negative)
            case "대체": ("replaces", .decision)
            default: ("uses", .semantic)
            }
            return Self(subject: pieces[0], predicate: rule.0, object: pieces[1], negated: pieces[3] == "하지 않",
                        category: rule.1, uncertain: pieces[3].hasPrefix("할"))
        }
        return nil
    }
}

extension SourceProjection {
    /// Retain the original Unicode substring as evidence. The extracted edge
    /// is always tentative until reviewed. A separate, literal passage edge
    /// keeps unmatched prose retrievable without inventing a relationship.
    mutating func read(_ text: String, anchor: MemoryEntity, field: String, category: MemoryClass = .semantic,
                       method: MemoryOrigin = .deterministic, trust: MemoryTrust = .statement,
                       until: Date? = nil, from: Date? = nil) {
        guard !text.isEmpty else { return }
        let chunks = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, line) in chunks.enumerated() where !line.isEmpty {
            var rest = line
            while !rest.isEmpty {
                let offset = line.distance(from: line.startIndex, to: rest.startIndex)
                var end = rest.index(rest.startIndex, offsetBy: 850, limitedBy: rest.endIndex) ?? rest.endIndex
                if end < rest.endIndex, let split = rest[..<end].lastIndex(where: \.isWhitespace), split != rest.startIndex {
                    end = split
                }
                let quote = String(rest[..<end])
                rest = rest[end...]
                let words = MemoryKey.clean(quote)
                guard !words.isEmpty else { continue }
                let location = "\(field) line \(index + 1)" + (offset == 0 ? "" : ", character \(offset + 1)")
                let value = MemoryEntity(.value, String(words.prefix(160)), key: MemoryKey.make("e", "passage", source.key, location, quote))
                append(anchor, "records", value, category, location, quote, trust: trust, method: method,
                       confidence: trust.established ? 1 : 0.6, from: from, until: until)
                if let item = ParsedRelationship.parse(quote) {
                    append(MemoryEntity(.concept, item.subject), item.predicate, MemoryEntity(.concept, item.object),
                           item.category, location, quote, trust: item.uncertain ? .speculative : .inference,
                           method: .pattern, confidence: item.uncertain ? 0.35 : 0.76,
                           from: from, until: until, negated: item.negated)
                }
            }
        }
    }
}

extension SourceProjection {
    /// Preserve line positions and pack short source lines into passages.
    /// This avoids turning every brace or blank line into a new vector.
    mutating func document(_ content: MemoryFile) {
        let anchor = MemoryEntity.record(.document, content.name, content.id)
        var pending = ""
        var start = 1
        var end = 1
        var offset = 0
        func paragraph(_ output: inout SourceProjection) {
            let raw = pending
            pending = ""
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let range = start == end ? "line \(start)" : "lines \(start)–\(end)"
            let location = "text " + range + (offset > 0 ? ", character \(offset + 1)" : "")
            let value = MemoryEntity(.value, String(MemoryKey.clean(raw).prefix(160)),
                                     key: MemoryKey.make("e", "document", content.id.uuidString, location, raw))
            output.append(anchor, "records", value, .semantic, location, raw, trust: .statement)
        }
        var lineNumber = 0
        var place = content.text.startIndex
        while place < content.text.endIndex {
            let split = content.text[place...].firstIndex(where: \.isNewline) ?? content.text.endIndex
            let next = split < content.text.endIndex ? content.text.index(after: split) : split
            let line = content.text[place..<split]
            let newLine = content.text[place..<next]
            lineNumber += 1
            if newLine.count + pending.count > 850 || (line.isEmpty && pending.count > 280) { paragraph(&self) }
            if pending.isEmpty { start = lineNumber; offset = 0 }
            end = lineNumber
            var remaining = newLine
            while let stop = remaining.index(remaining.startIndex, offsetBy: 850, limitedBy: remaining.endIndex), stop < remaining.endIndex {
                pending = String(remaining[..<stop])
                paragraph(&self)
                remaining = remaining[stop...]
                offset += 850
            }
            pending += remaining
            place = next
            guard !line.isEmpty, line.utf8.count < 1_500 else { continue }
            let clean = MemoryKey.clean(String(line))
            let location = "text line \(lineNumber)"
            if let item = ParsedRelationship.parse(clean) {
                append(MemoryEntity(.concept, item.subject), item.predicate, MemoryEntity(.concept, item.object),
                       item.category, location, String(line), trust: item.uncertain ? .speculative : .inference,
                       method: .pattern, confidence: item.uncertain ? 0.35 : 0.76, negated: item.negated)
            }
            let parts = clean.split(separator: " ")
            if parts.count >= 2, ["import", "use", "from"].contains(parts[0]) {
                let name = parts[1].prefix { $0.isLetter || $0.isNumber || "_.".contains($0) }
                guard !name.isEmpty, name.count < 140 else { continue }
                append(anchor, "imports", MemoryEntity(.tool, String(name)), .semantic,
                       location, String(line), trust: .inference, method: .pattern, confidence: 0.86)
            }
        }
        paragraph(&self)
    }
}
