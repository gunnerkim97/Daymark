import Foundation
import DaymarkCore

extension Command {
    static var references: [Command] {
        let target: [Field] = [
            Field("note", "Source note UUID from graph audit.", required: true),
            Field("title", "Written title inside the brackets, without the brackets.", required: true),
            Field("target", "Destination note UUID or auto to remove a prior choice and use title matching.", required: true)
        ]
        return [
            Command("graph audit", "List written note references by source and title, without surrounding text. Defaults to unresolved.", .read, [
                .note, .query, Field("state", "Filter references by status.", options: ["unresolved", "all"] + ReferenceAudit.State.allCases.map(\.rawValue)),
                Field("limit", "Number of titles per page. Default 20.", .integer, bounds: 1...40),
                Field("offset", "Number of titles to skip.", .integer, bounds: 0...10_000_000)
            ]),
            Command("graph review", "Preview the previous and proposed destinations of one written title in one source note.", .read, target),
            Command("graph resolve", "Commit the reviewed reference choice. The source text and explicit links are unchanged.", .write,
                    target + [Field("digest", "Digest returned by graph review with the identical inputs.", required: true)])
        ]
    }
}

extension DaymarkAPI {
    func references(_ name: String, _ p: Parameters) throws -> Object {
        let service = ReferenceService(database: db)
        func summary(_ note: Note) -> Object {
            ["id": note.id.uuidString, "title": String(note.title.prefix(180)), "origin": String(note.origin.prefix(80)),
             "address": DaymarkLink.record(.note, note.id).address]
        }
        if name == "graph audit" {
            let audit = try service.audit()
            let source = try p.optionalID("note")
            if let source, audit.note(source) == nil { throw DaymarkError("That source note is unavailable.") }
            let state = p.string("state", "unresolved")
            var entries = audit.filtered(state: ReferenceAudit.State(rawValue: state), source: source, query: p.string("query"))
            if state == "unresolved" { entries.removeAll { !$0.state.needsReview } }
            let start = p.integer("offset"), limit = p.integer("limit", 20)
            let page = entries.dropFirst(start).prefix(limit)
            let rows: [Object] = page.map { entry in
                var row: Object = [
                    "note": entry.id.noteID.uuidString, "title": entry.text, "state": entry.state.rawValue,
                    "occurrences": entry.occurrences, "line": entry.line,
                    "range": ["location": entry.range.location, "length": entry.range.length],
                    "matches": entry.matches, "candidates": audit.matches(for: entry).prefix(6).compactMap(audit.note).map(summary)
                ]
                row["source"] = audit.note(entry.id.noteID).map(summary)
                row["choice"] = entry.choice?.uuidString
                row["destination"] = entry.destination.flatMap(audit.note).map(summary)
                return row
            }
            var result: Object = ["items": rows, "total": entries.count]
            if start + page.count < entries.count { result["nextOffset"] = start + page.count }
            return result
        }
        let source = try p.id("note"), title = p.string("title")
        let target = p.string("target") == "auto" ? nil : try p.id("target")
        if name == "graph review" {
            let review = try service.audit().preview(source: source, title: title, target: target)
            var result: Object = [
                "source": summary(review.source), "title": review.entry.text,
                "before": review.entry.state.rawValue, "after": review.state.rawValue, "line": review.entry.line,
                "occurrences": review.entry.occurrences, "digest": review.digest, "changesText": false
            ]
            result["previous"] = review.previous.map(summary)
            result["destination"] = review.next.map(summary)
            result["previousChoice"] = review.entry.choice?.uuidString
            result["choice"] = review.choice?.uuidString
            return result
        }
        guard name == "graph resolve" else { throw DaymarkError("Unknown reference action.") }
        let result = try service.apply(source: source, title: title, target: target, digest: p.string("digest"))
        return ["source": summary(result.saved), "version": try Wire.digest(result.saved), "changesText": false, "applied": true]
    }
}
