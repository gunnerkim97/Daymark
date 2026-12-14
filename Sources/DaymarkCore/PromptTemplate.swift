import Foundation

/// Only the original template is tokenized. Text entered into a field can
/// contain any placeholder syntax without prompting a second expansion.
public struct PromptTemplate: Sendable {
    public struct Field: Identifiable, Equatable, Codable, Sendable {
        public enum Kind: String, Codable, Sendable { case text, number, date }
        public let name: String
        public let kind: Kind
        public var id: String { name }

        public func checked(_ input: String) throws -> String {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { throw DaymarkError("Enter a value for \(name).") }
            guard value.count <= 4000, value.utf8.count <= 32_768, !value.contains("\0") else {
                throw DaymarkError("Use up to 4,000 characters in \(name).")
            }
            switch kind {
            case .text: break
            case .number:
                guard value.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(value), (1...999_999).contains(n) else {
                    throw DaymarkError("Use a whole number from 1 to 999,999 for \(name).")
                }
            case .date:
                let calendar = Calendar(identifier: .gregorian)
                guard value.utf8.count == 10, let date = TaskCapture.date(value, calendar: calendar),
                      AgentUsageReport.dayKey(date, calendar: calendar) == value else {
                    throw DaymarkError("Use a valid date in YYYY-MM-DD format for \(name).")
                }
            }
            return value
        }
    }

    public enum Part: Sendable { case text(String), field(Field) }
    public let parts: [Part]
    public let fields: [Field]

    public init(_ source: String) throws {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              source.count <= AgentService.promptLimit, source.utf8.count <= 128_000, !source.contains("\0") else {
            throw DaymarkError("Write a prompt of up to \(AgentService.promptLimit.formatted()) characters.")
        }
        var parts = [Part]()
        var fields = [Field]()
        var rest = source[...]
        while let opening = rest.range(of: "{{") {
            let prefix = String(rest[..<opening.lowerBound])
            guard !prefix.contains("}}") else { throw DaymarkError("Remove the extra closing braces.") }
            parts.append(.text(prefix))
            let afterOpening = rest[opening.upperBound...]
            guard let closing = afterOpening.range(of: "}}") else {
                throw DaymarkError("Close the input with two braces, as in {{Goal}}.")
            }
            let spec = afterOpening[..<closing.lowerBound].components(separatedBy: ":")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let name = spec[0]
            let disallowed = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "{}="))
            guard !name.isEmpty, name.count <= 36, name.utf8.count <= 256,
                  name.rangeOfCharacter(from: disallowed) == nil else {
                throw DaymarkError("Use an input name of 1 to 36 characters, such as {{Audience}}.")
            }
            guard spec.count <= 2, let kind = Field.Kind(rawValue: spec.count == 1 ? "text" : spec[1]) else {
                throw DaymarkError("Choose text, number or date for \(name).")
            }
            let field = Field(name: name, kind: kind)
            if let prior = fields.first(where: { $0.name == name }) {
                guard prior == field else { throw DaymarkError("Use the same type each time you refer to \(name).") }
            } else {
                fields.append(field)
                guard fields.count <= 8 else { throw DaymarkError("Use up to eight different inputs.") }
            }
            parts.append(.field(field))
            rest = afterOpening[closing.upperBound...]
        }
        guard !rest.contains("}}") else { throw DaymarkError("Remove the extra closing braces.") }
        parts.append(.text(String(rest)))
        self.parts = parts
        self.fields = fields
    }

    public func fill(_ values: [String: String]) throws -> String {
        guard Set(values.keys).isSubset(of: Set(fields.map(\.name))) else {
            throw DaymarkError("Use only the named inputs in this playbook.")
        }
        var checked = [String: String]()
        for field in fields {
            checked[field.name] = try field.checked(values[field.name] ?? "")
        }
        var result = ""
        for part in parts {
            switch part {
            case .text(let text): result += text
            case .field(let field): result += checked[field.name] ?? ""
            }
            guard result.utf8.count <= 128_000 else { throw DaymarkError("Shorten the filled prompt.") }
        }
        let prompt = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, prompt.count <= AgentService.promptLimit else {
            throw DaymarkError("Keep the filled prompt within \(AgentService.promptLimit.formatted()) characters.")
        }
        return prompt
    }
}
