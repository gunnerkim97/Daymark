import Foundation

/// Match only complete cell values or a documented selector. A sample
/// cannot smuggle a constant such as a person's name into a saved rule.
public struct TransformInference: Sendable {
    public static let limit = 64

    public struct Choice: Identifiable, Sendable {
        public let id: Int
        public let text: String
        public let patterns: [TransformPattern]
    }

    public struct Question: Sendable {
        public let record: Int
        public let choices: [Choice]
    }

    public let patterns: [TransformPattern]
    public let question: Question?
    public var resolved: TransformPattern? { patterns.count == 1 ? patterns.first : nil }

    /// Record numbers follow Table Lab, counting the header as record 1.
    public init(source: TableSource, record: Int, example: String) throws {
        guard record >= 2, record - 2 < source.rows.count else { throw DaymarkError("Choose a data record.") }
        guard example.utf8.count <= 2048, example.count <= 320, !example.isEmpty else {
            throw DaymarkError("Give a short example using the displayed values, up to 320 characters.")
        }
        var search = Search(columns: source.columns, row: source.rows[record - 2], example: example)
        try search.walk(0, fields: [])
        guard !search.matches.isEmpty else {
            throw DaymarkError("No rule fits. Use a shown value, word, initials or email part. Separate fields with spaces or punctuation. You can also build a rule by hand.")
        }
        try self.init(source: source, patterns: search.matches)
    }

    /// Minimize expected number of surviving patterns with equal prior
    /// weights. Prefer a fully populated row and break ties by source order.
    /// If every complete record agrees, ask for the exact field choice.
    public init(source: TableSource, patterns: [TransformPattern]) throws {
        guard (1...Self.limit).contains(patterns.count), Set(patterns).count == patterns.count else {
            throw DaymarkError("Choose between one and 64 distinct rules.")
        }
        self.patterns = patterns
        let plans = try patterns.map { try TransformPlan($0, source: source) }
        var best: Question?
        var score = patterns.count * patterns.count
        if plans.count > 1 {
            for (index, row) in source.rows.enumerated() {
                if index.isMultiple(of: 32) { try Task.checkCancellation() }
                var outputs = [String]()
                var groups = [String: [TransformPattern]]()
                for plan in plans {
                    guard let value = plan.apply(row).value, value.utf8.count <= 2048, value.count <= 320 else {
                        outputs.removeAll()
                        break
                    }
                    if groups[value] == nil { outputs.append(value) }
                    groups[value, default: []].append(plan.pattern)
                }
                guard outputs.count > 1 else { continue }
                let cost = groups.values.reduce(0) { $0 + $1.count * $1.count }
                guard cost < score else { continue }
                let choices = outputs.enumerated().map { Choice(id: $0.offset, text: $0.element, patterns: groups[$0.element] ?? []) }
                best = Question(record: index + 2, choices: choices)
                score = cost
                if cost == patterns.count { break }
            }
        }
        question = best
    }

    private struct Search {
        struct Token {
            let column: String
            let part: TransformPattern.Part
            let text: [Character]
        }

        struct Suffix: Hashable {
            let position: Int
            let used: Int
        }
        var impossible = Set<Suffix>()
        var matches = [TransformPattern]()
        var available = [Character: [Token]]()
        let input: [Character]
        var budget = 100_000
        var overflow: DaymarkError {
            DaymarkError("Too many rules fit this example. Try a record with more distinct values or build a rule by hand.")
        }

        init(columns: [String], row: [String], example: String) {
            input = Array(example)
            for (name, value) in zip(columns, row) {
                for part in TransformPattern.Part.allCases {
                    // If a selector would leave the example unchanged, it must
                    // be chosen explicitly in the manual editor.
                    if let text = part.extract(value), text.utf8.count <= 2048,
                       let first = text.first, part == .whole || text != value {
                        available[first, default: []].append(Token(column: name, part: part, text: Array(text)))
                    }
                }
            }
        }

        mutating func walk(_ position: Int, fields: [TransformPattern.Field]) throws {
            try Task.checkCancellation()
            // Equivalent columns can have the same text. Cache only failed
            // suffixes so every successful field combination remains visible.
            let suffix = Suffix(position: position, used: fields.count)
            guard !impossible.contains(suffix) else { return }
            let count = matches.count
            defer { if matches.count == count { impossible.insert(suffix) } }
            let tail = String(input[position...])
            if !fields.isEmpty && TransformPattern.separator(tail) {
                let pattern = TransformPattern(fields, suffix: tail)
                try pattern.validate()
                matches.append(pattern)
                guard matches.count <= TransformInference.limit else { throw overflow }
            }
            guard fields.count < TransformPattern.fieldLimit else { return }
            let end = min(input.count, position + TransformPattern.separatorLimit + 1)
            for offset in position..<end {
                let separator = String(input[position..<offset])
                guard TransformPattern.separator(separator) else { break }
                for token in available[input[offset]] ?? [] {
                    budget -= 1
                    guard budget >= 0 else { throw overflow }
                    guard input[offset...].starts(with: token.text) else { continue }
                    let field = TransformPattern.Field(token.column, part: token.part, before: separator)
                    try walk(offset + token.text.count, fields: fields + [field])
                }
            }
        }
    }
}
