import Foundation
import DaymarkCore

extension Command {
    static var transformTools: [Command] {
        let input = [
            Field("data", "CSV or tab-separated text with a header, up to 32 KB. Never a file path.", required: true),
            Field("separator", "Column separator, comma by default.", options: TableSource.Separator.allCases.map(\.rawValue))
        ]
        return [
            Command("transform list", "List explicitly shared column rules. No source rows, examples or corrections.", .read, Field.paging),
            Command("transform preview", "Apply a shared rule to supplied text in memory. Review missing, duplicate and unsafe spreadsheet cells.",
                    .read, [.id] + input + Field.paging),
            Command("transform infer", "Find column rules for an example. Ask about the distinguishing record or choose a pattern explicitly. No writes.",
                    .read, input + [
                        Field("record", "Data record used as an example, counting the header as 1. Defaults to 2.", .integer, bounds: 2...10001),
                        Field("example", "Desired output for this record, up to 320 characters.", required: true),
                        Field("choice", "Preview exactly one of the returned numbered rules.", .integer, bounds: 1...TransformInference.limit)
                    ] + Field.paging)
        ]
    }
}

extension DaymarkAPI {
    func transforms(_ command: String, _ p: Parameters) throws -> Object {
        if command == "transform list" {
            let rules = try db.all(TransformRule.self).filter(\.shared)
            return try p.page(rules) { try Wire.object($0) }
        }
        guard let separator = TableSource.Separator(rawValue: p.string("separator", "comma")),
              p.string("data").utf8.count <= 32 * 1024 else { throw DaymarkError("Send up to 32 KB of delimited text with headings.") }
        let source = try TableSource(data: Data(p.string("data").utf8), separator: separator)
        func preview(_ pattern: TransformPattern) throws -> Object {
            let result = try TransformResult(source: source, pattern: pattern)
            var object = try p.page(result.rows) { try Wire.object($0) }
            object["pattern"] = try Wire.object(pattern)
            object["warnings"] = result.warnings
            object["duplicates"] = result.duplicates
            return object
        }
        if command == "transform preview" {
            guard let rule = try db.get(TransformRule.self, id: p.id()), rule.shared else {
                throw DaymarkError("Select a rule shared in Transforms.")
            }
            return try preview(rule.pattern)
        }
        guard command == "transform infer" else { throw DaymarkError("Unknown transform command.") }
        let search = try TransformInference(source: source, record: p.integer("record", 2), example: p.string("example"))
        if p.has("choice") {
            let index = p.integer("choice") - 1
            guard search.patterns.indices.contains(index) else { throw DaymarkError("Choose one of the numbered rules.") }
            return try preview(search.patterns[index])
        }
        if let pattern = search.resolved { return try preview(pattern) }
        let numbers = Dictionary(uniqueKeysWithValues: search.patterns.enumerated().map { ($1, $0 + 1) })
        var response: Object = [
            "rules": try search.patterns.enumerated().map { index, item -> Object in
                ["choice": index + 1, "pattern": try Wire.object(item)]
            },
            "requiresChoice": true
        ]
        if let question = search.question {
            response["record"] = question.record
            response["options"] = question.choices.map { choice -> Object in
                ["value": choice.text, "choices": choice.patterns.compactMap { numbers[$0] }]
            }
        }
        return response
    }
}
