import Foundation
import DaymarkCore

extension Command {
    static var proofs: [Command] {
        [
            Command("proof list", "List visual reviews and unresolved counts. Does not return images.", .read, Field.paging),
            Command("proof show", "Locate the current screenshot regions for a proof, with original coordinates. No images or review notes.", .read,
                    [.id, Field("expected", "Include guidance written by the reviewer.", .boolean)] + Field.paging),
            Command("proof flag", "Flag a region on the current revision. Only a person in Daymark can accept a change.", .write,
                    [.id, .title, Field("ifVersion", "Version from proof show.", required: true),
                     Field("revision", "Exact current revision UUID.", required: true),
                     Field("x", "Left pixel, starting at zero.", .integer, required: true, bounds: 0...8191),
                     Field("y", "Top pixel, starting at zero.", .integer, required: true, bounds: 0...8191),
                     Field("width", "Width in pixels.", .integer, required: true, bounds: 1...8192),
                     Field("height", "Height in pixels.", .integer, required: true, bounds: 1...8192),
                     Field("expected", "Describe the expected result."),
                     Field("task", "Link an existing task by UUID.")])
        ]
    }
}

extension DaymarkAPI {
    func proofs(_ command: String, _ p: Parameters) throws -> Object {
        func row(_ proof: VisualProof) throws -> Object {
            let revision = proof.current
            return ["id": proof.id.uuidString, "title": proof.title, "version": try Wire.digest(proof),
                    "appearance": proof.appearance.rawValue, "locale": proof.locale,
                    "revisions": proof.versions.count, "current": try Wire.object(revision),
                    "open": proof.count(.open), "verify": proof.count(.check), "accepted": proof.count(.accepted)]
        }
        let offset = p.integer("offset"), limit = p.integer("limit", 25)
        switch command {
        case "proof list":
            let all = try db.all(VisualProof.self)
            let items = try all.dropFirst(offset).prefix(limit).map(row)
            var result: Object = ["items": items, "total": all.count]
            if offset + items.count < all.count { result["nextOffset"] = offset + items.count }
            return result
        case "proof show":
            let proof = try fetch(VisualProof.self, p.id())
            try proof.validate()
            var result = try row(proof)
            result["coordinates"] = "Top-left origin, oriented pixels. Width and height exclude the far edge."
            result["versions"] = try proof.versions.map(Wire.object)
            let issues = try proof.issues.dropFirst(offset).prefix(limit).map { item -> Object in
                var value: Object = ["id": item.id.uuidString, "title": item.title,
                                     "state": item.state(at: proof.current).rawValue,
                                     "originalRevision": item.version.uuidString, "originalRegion": try Wire.object(item.region)]
                if let region = proof.region(for: item, on: proof.current) { value["region"] = try Wire.object(region) }
                if let task = item.taskID { value["task"] = task.uuidString }
                if p.flag("expected") { value["expected"] = item.expected }
                return value
            }
            result["issues"] = issues
            result["total"] = proof.issues.count
            if offset + issues.count < proof.issues.count { result["nextOffset"] = offset + issues.count }
            return result
        case "proof flag":
            let proof = try fetch(VisualProof.self, p.id())
            try p.checkVersion(proof)
            guard try p.id("revision") == proof.current.id else { throw DaymarkError("Inspect the current revision before adding a pin.") }
            let area = ProofRegion(x: p.integer("x"), y: p.integer("y"), width: p.integer("width"), height: p.integer("height"))
            let pin = try VisualProof.Issue(title: p.string("title"), expected: p.string("expected"), version: proof.current.id,
                                            region: area, taskID: p.optionalID("task"))
            let after = try proof.adding(pin)
            try ProofService(database: db).replace(proof, with: after)
            var result = try row(after)
            result["issue"] = pin.id.uuidString
            return result
        default: throw DaymarkError("Unknown proof command.")
        }
    }
}
