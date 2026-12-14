import Foundation

/// A saved formatter is a list of column references and visible punctuation.
/// There is no embedded code, stateful expression or reference to a source file.
public struct TransformPattern: Hashable, Codable, Sendable {
    public enum Part: String, Codable, Sendable, CaseIterable {
        case whole, trimmed, firstWord, lastWord, initials, uppercase, lowercase, mailbox, domain

        public var title: String {
            switch self {
            case .whole: return "Whole value"
            case .trimmed: return "Trim ends"
            case .firstWord: return "First word"
            case .lastWord: return "Last word"
            case .initials: return "Initials"
            case .uppercase: return "Uppercase"
            case .lowercase: return "Lowercase"
            case .mailbox: return "Before @"
            case .domain: return "After @"
            }
        }

        /// String operations preserve digits, emoji and combining sequences.
        /// A missing piece is a request for review, never an empty field.
        func extract(_ input: String) -> String? {
            let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            switch self {
            case .whole: return input
            case .trimmed: return clean
            case .firstWord: return clean.split(whereSeparator: \.isWhitespace).first.map(String.init)
            case .lastWord: return clean.split(whereSeparator: \.isWhitespace).last.map(String.init)
            case .initials: return String(clean.split(whereSeparator: \.isWhitespace).compactMap(\.first))
            case .uppercase: return input.uppercased()
            case .lowercase: return input.lowercased()
            case .mailbox, .domain:
                let parts = clean.split(separator: "@", omittingEmptySubsequences: false)
                guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && !$0.contains(where: \.isWhitespace) }) else { return nil }
                return String(parts[self == .mailbox ? 0 : 1])
            }
        }
    }

    public struct Field: Hashable, Codable, Sendable {
        public var column: String
        public var part: Part
        public var before: String
        public init(_ column: String, part: Part = .whole, before: String = "") {
            self.column = column
            self.part = part
            self.before = before
        }
    }

    public var fields: [Field]
    public var suffix: String
    public init(_ fields: [Field], suffix: String = "") {
        self.fields = fields
        self.suffix = suffix
    }

    public static let fieldLimit = 4
    public static let separatorLimit = 12
    static let punctuation = Set(" -_/#:,.()[]{}@!?'\"%&+~|<>*^=‘’“”–—·・／、，…".unicodeScalars)
    static func separator(_ text: String) -> Bool {
        text.unicodeScalars.count <= separatorLimit && text.unicodeScalars.allSatisfy(punctuation.contains)
    }
    /// Keep emoji and joined scripts intact without accepting line breaks,
    /// direction overrides or hidden control characters in a saved label.
    static func label(_ text: String) -> Bool {
        !text.isEmpty && text == text.trimmingCharacters(in: .whitespacesAndNewlines) &&
        text.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return false
            case .format: return scalar.value == 0x200C || scalar.value == 0x200D
            default: return true
            }
        }
    }
    public func validate() throws {
        guard (1...Self.fieldLimit).contains(fields.count) else { throw DaymarkError("Choose between one and four fields.") }
        guard fields.allSatisfy({ Self.label($0.column) && $0.column.count <= 100 && $0.column.utf8.count <= 512
        }) else { throw DaymarkError("Use short column names without tabs or line breaks.") }
        guard fields.allSatisfy({ Self.separator($0.before) }), Self.separator(suffix) else {
            throw DaymarkError("Separate fields with spaces or punctuation, up to 12 characters at a time.")
        }
    }
}

/// Compile heading lookups once. A reordered table is fine. A renamed field
/// needs a person to choose its replacement.
struct TransformPlan {
    let pattern: TransformPattern
    let indices: [Int]
    init(_ pattern: TransformPattern, source: TableSource) throws {
        try pattern.validate()
        self.pattern = pattern
        indices = try pattern.fields.map { try source.column($0.column) }
    }

    func apply(_ row: [String]) -> (value: String?, missing: [String]) {
        var result = ""
        var missing = [String]()
        for (field, i) in zip(pattern.fields, indices) {
            guard row.indices.contains(i), let value = field.part.extract(row[i]) else {
                if !missing.contains(field.column) { missing.append(field.column) }
                continue
            }
            result += field.before
            result += value
        }
        return (missing.isEmpty ? result + pattern.suffix : nil, missing)
    }
}

/// Examples, source rows, corrections and output strings never enter this record.
public struct TransformRule: Record {
    public static let kind = "transformRule"
    public let id: UUID
    public var name: String
    public let pattern: TransformPattern
    public var shared: Bool
    public init(name: String, pattern: TransformPattern) {
        id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pattern = pattern
        shared = false
    }
    public func validate() throws {
        guard TransformPattern.label(name), name.count <= 80, name.utf8.count <= 480 else {
            throw DaymarkError("Choose a name up to 80 characters on one line.")
        }
        try pattern.validate()
    }

    /// Tool sharing is a decision on this Mac. It never travels with a rule
    /// imported through portable JSON or selective recovery.
    public var privateCopy: Self {
        var copy = self
        copy.shared = false
        return copy
    }
}

public struct TransformService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }
    public func replace(_ before: TransformRule?, with next: TransformRule?) throws {
        guard let id = before?.id ?? next?.id, before == nil || next == nil || before?.id == next?.id else {
            throw DaymarkError("Choose a single rule.")
        }
        try next?.validate()
        try database.transaction {
            guard try database.get(TransformRule.self, id: id) == before else {
                throw DaymarkError("The saved rule changed. Review the latest version first.")
            }
            if let next {
                guard try !database.all(TransformRule.self).contains(where: {
                    $0.id != next.id && $0.name.caseInsensitiveCompare(next.name) == .orderedSame
                }) else { throw DaymarkError("Choose a different rule name.") }
                try database.save(next)
            } else { try database.delete(TransformRule.self, id: id) }
        }
    }
}
