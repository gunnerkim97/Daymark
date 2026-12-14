import Foundation

/// Standalone checks for an actual pair of JSON Lines exports. Neither the
/// parser nor these tests need to open a database or load the app.
@main enum ModelTests {
    typealias Row = [String: Any]
    struct Failure: Error { let message: String }

    static func check(_ ok: Bool, _ message: String, line: Int = #line) throws {
        guard ok else { throw Failure(message: "Line \(line) — \(message)") }
    }

    static func require<T>(_ value: T?, line: Int = #line) throws -> T {
        guard let value else { throw Failure(message: "Missing example data at line \(line)") }
        return value
    }

    static func bytes(_ row: Row) throws -> Data {
        try JSONSerialization.data(withJSONObject: row, options: .sortedKeys)
    }

    static func row(_ fact: SnapshotFact) throws -> Row {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try require(JSONSerialization.jsonObject(with: encoder.encode(fact)) as? Row)
    }

    static func file(_ rows: [Row]) throws -> Snapshot {
        var data = Data()
        for row in rows {
            data.append(try bytes(row))
            data.append(10)
        }
        return try Snapshot(bytes: data)
    }

    static func expect(_ issue: ReadIssue, data: Data, line: Int = #line) throws {
        do {
            _ = try Snapshot(bytes: data)
            throw Failure(message: "Unexpectedly accepted invalid input at line \(line)")
        } catch let error as ReadIssue {
            try check(error == issue, "Wrong read error", line: line)
        }
    }

    static func sample(_ early: Snapshot, _ late: Snapshot) throws {
        let comparison = Comparison(earlier: early, later: late)
        let expected: [ChangeFilter: Int] = [.changes: 6, .revised: 2, .added: 3, .absent: 1, .same: 3]
        try check(comparison.hasOverlap && !comparison.scopesDiffer, "The example keeps one project")
        try check(comparison.counts == expected && comparison.rows.count == 9, "Comparison totals")
        for (mode, count) in expected {
            let matches = comparison.matching(mode, query: "  \n", reveal: false)
            try check(matches.count == count && Set(matches.map(\.id)).count == count, "Filter totals")
            for item in matches {
                try check(comparison.find(item.id)?.id == item.id, "Stable row identity")
            }
        }
        let corrected = try require(comparison.rows.first { $0.later?.supersededBy != nil })
        let original = try require(corrected.earlier)
        let later = try require(corrected.later)
        try check(later.revision == original.revision, "The export retains the claim revision on correction")
        try check(corrected.state == .revised && corrected.differences.contains("Replaced"), "Explicit supersession")
        try check(corrected.differences.contains("Dates") && later.validUntil != nil, "Validity changed")
        let replacement = try require(comparison.replacement(of: later))
        try check(replacement.state == .added && replacement.later?.object.name == "Pearl cotton",
                  "Follow the link to the corrected decision")
        let reverse = Comparison(earlier: late, later: early)
        try check(reverse.find(corrected.id)?.differences.contains("Replacement cleared") == true, "Reverse a correction")
        try check(reverse.counts[.added] == 1 && reverse.counts[.absent] == 3, "Reverse one-sided counts")
        let extra = try require(comparison.rows.first { $0.later?.evidenceCount == 2 })
        try check(extra.earlier?.evidenceCount == 1 && extra.differences.contains("Evidence"), "Added support")
        let matched = comparison.matching(.added, query: "한강제지", reveal: false)
        try check(matched.count == 1 && matched.first?.later?.object.name == "한강제지", "Korean object search")
        let removed = try require(comparison.rows.first { $0.state == .absent })
        try check(removed.visible(false) == nil && removed.visible(true)?.subject.name == "Flyer", "Reveal earlier text")
        try check(comparison.matching(.changes, query: "flyer", reveal: false).isEmpty, "Withheld title")
        try check(comparison.matching(.absent, query: "flyer", reveal: true).map(\.id) == [removed.id], "Revealed title")
        let noChanges = Comparison(earlier: early, later: early)
        try check(noChanges.counts[.same] == 6 && noChanges.matching(.changes, query: "", reveal: true).isEmpty,
                  "A repeat export has no changed rows")
    }

    static func revisions(_ source: Row) throws {
        let original = try file([source])
        var revised = source
        var subject = try require(source["subject"] as? Row)
        subject["name"] = "Old private name"
        subject["aliases"] = ["Öld private alias", "옛 별명"]
        revised["subject"] = subject
        let earlier = try file([revised])
        let rename = Comparison(earlier: earlier, later: original)
        try check(rename.rows.first?.differences == ["Wording"], "Rename in place")
        for term in ["private name", "Öld private alias", "옛 별명"] {
            try check(rename.matching(.revised, query: term, reveal: false).isEmpty, "Hidden old wording")
            try check(rename.matching(.revised, query: term, reveal: true).count == 1, "Reveal old wording")
        }

        var quoted = try require(source["evidence"] as? [Row])
        quoted[0]["quote"] = "New words\nDifferent line"
        let edits: [(String, Any, String)] = [
            ("negated", true, "Wording"),
            ("trust", "rejected", "Review"),
            ("evidence", quoted, "Evidence"),
            ("origins", ["firsthand": 1, "traced": 0, "unresolved": 0], "Origins"),
            ("confidence", 0.25, "Assessment"),
            ("revision", String(repeating: "a", count: 64), "Revision"),
            ("updated", "2000-05-06T07:08:09Z", "Timestamp")
        ]
        for (key, newValue, label) in edits {
            revised = source
            revised[key] = newValue
            let change = try Comparison(earlier: original, later: file([revised]))
            try check(change.rows.first?.differences == [label], "Single field change for \(key)")
        }
    }

    static func links(_ source: Row, _ status: Row) throws {
        let a = UUID(), b = UUID()
        var mod = source
        mod["project"] = a.uuidString
        var next = mod
        let nextID = "f" + String(repeating: "3", count: 32)
        next["id"] = nextID
        mod["supersededBy"] = nextID
        var other = mod
        other["project"] = b.uuidString
        var unassigned = mod
        unassigned.removeValue(forKey: "project")
        let first = try file([mod])
        let second = try file([other])
        let switched = Comparison(earlier: first, later: second)
        try check(!switched.hasOverlap && switched.scopesDiffer, "Disjoint projects")
        try check(switched.rows.count == 2 && switched.counts[.added] == 1 && switched.counts[.absent] == 1,
                  "Moving to a different project keeps the identities apart")

        let all = try file([mod, next, other, unassigned])
        let mixed = Comparison(earlier: first, later: all)
        let id = try require(source["id"] as? String)
        let item = try require(mixed.find(.init(project: a, id: id))?.later)
        try check(mixed.hasOverlap && mixed.scopesDiffer && mixed.rows.count == 4, "Partial scope overlap")
        try check(mixed.replacement(of: item)?.id.id == nextID, "Same-project replacement")
        try check(mixed.related(to: item).map(\.id.id) == [nextID], "Deduplicate connections sharing both ends")
        for project in [b, nil] as [UUID?] {
            let isolated = try require(mixed.find(.init(project: project, id: id))?.later)
            try check(mixed.replacement(of: isolated) == nil && mixed.related(to: isolated).isEmpty,
                      "No replacement or neighbors across projects")
        }
        let vanished = Comparison(earlier: all, later: first)
        try check(vanished.replacement(of: item) == nil && vanished.related(to: item).isEmpty,
                  "Missing items stay out of the later graph")

        var sameStatus = status
        var endpoint = try require(status["subject"] as? Row)
        endpoint["id"] = "e" + String(repeating: "9", count: 32)
        sameStatus["id"] = nextID
        sameStatus["subject"] = endpoint
        let statuses = try file([status, sameStatus])
        let shared = Comparison(earlier: statuses, later: statuses)
        for fact in statuses.rows.values {
            try check(shared.related(to: fact).isEmpty, "A shared scalar status and equal names do not connect records")
        }
    }

    static func parsing(_ source: Row) throws {
        let one = try bytes(source)
        let line = one + Data([10])
        try check(try Snapshot(bytes: one).rows.count == 1, "Final newline is optional")
        try check(try Snapshot(bytes: one + Data([13, 10])).rows.count == 1, "CRLF line endings")
        try expect(.empty, data: Data())
        try expect(.duplicate(2), data: line + one)
        try expect(.line(2), data: line + Data([10]))
        try expect(.line(2), data: line + Data([255]))
        try expect(.line(2), data: line + Data("{}".utf8))
        try expect(.line(1), data: Data(repeating: 32, count: 1_048_577) + one)
        var subject = try require(source["subject"] as? Row)
        subject["aliases"] = Array(repeating: "alias", count: 33)
        let passage = try require((source["evidence"] as? [Row])?.first)
        var unknownEntity = subject
        unknownEntity["aliases"] = [String]()
        unknownEntity["kind"] = "invalid"
        var nullEntity = unknownEntity
        nullEntity["kind"] = "concept"
        nullEntity["id"] = "e\u{0000}01"
        let nonhex = String(repeating: "z", count: 64)
        var malformedPassage = passage
        malformedPassage["revision"] = nonhex
        let bad: [(String, Any)] = [
            ("id", "f\u{0000}01"), ("object", nullEntity), ("subject", unknownEntity),
            ("category", "madeUp"), ("method", "invalid"), ("revision", nonhex),
            ("evidence", [malformedPassage]), ("evidence", [Row]()),
            ("origins", ["firsthand": -1, "traced": 0, "unresolved": 0]),
            ("id", ""), ("trust", "invented"), ("revision", "short"), ("subject", subject),
            ("confidence", 2), ("evidenceCount", 0), ("evidence", Array(repeating: passage, count: 13)),
            ("updated", "yesterday")
        ]
        for (key, value) in bad {
            var broken = source
            broken[key] = value
            try expect(.line(1), data: bytes(broken))
        }
    }

    static func main() {
        do {
            try check(CommandLine.arguments.count == 2, "Supply the folder with the two example exports")
            let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let early = try Snapshot(file: folder.appendingPathComponent("Earlier.jsonl"))
            let late = try Snapshot(file: folder.appendingPathComponent("Later.jsonl"))
            try sample(early, late)
            let source = try row(require(early.rows.values.first { $0.predicate == "decided" }))
            let status = try row(require(early.rows.values.first { $0.predicate == "has_status" }))
            try revisions(source)
            try links(source, status)
            try parsing(source)
            print("Changes verified filters, evidence, revisions, privacy, scope, connections and invalid files.")
        } catch {
            let message = (error as? Failure)?.message ?? "Could not run the export checks."
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }
}
