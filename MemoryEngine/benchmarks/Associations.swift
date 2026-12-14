// Association benchmark over separate synthetic notes with a labeled
// four-source rationale chain. A docket key appears only in its anchor.
// This measures candidate coverage given canonicalized graph edges.
// The exact path check additionally supplies both endpoint identities.
import DaymarkCore
import Foundation

private struct Dossier {
    let docket: String
    let rows: [SampleEdge]
    let answer: [String]

    init(_ index: Int, privateReviewers: Bool) {
        let material = [
            ["print on cotton stock", "avoid reflected light", "the lighting test", "request a second proof"],
            ["keep the SQLite archive", "allow offline reading", "the field trial", "retest without a connection"],
            ["omit the raw recordings", "respect consent limits", "the research agreement", "send a redacted transcript"],
            ["move to the lower hall", "allow wheelchair access", "the lift inspection", "update the entrance map"],
            ["use a borrowed camera", "meet the spending limit", "the latest budget", "reserve a spare battery"],
            ["hire another editor", "proofread Korean captions", "the translation review", "book a final check"]
        ][index % 6]
        let tag = "Meridian\(317 + index)"
        docket = tag
        let nodes = ["case", "decision", "constraint", "evidence", "next"].map { "\($0)-\(index)" }
        let claims = [
            "\(tag) approved a proposal to \(material[0]).",
            "The team chose to \(material[0]) to \(material[1]).",
            "The requirement to \(material[1]) came from \(material[2]).",
            "The follow-up from \(material[2]) was to \(material[3])."
        ]
        let predicates = ["approved", "requires", "documented_by", "recommends"]
        var edges = [SampleEdge]()
        func append(_ from: String, _ verb: String, _ to: String, _ body: String) {
            // Shuffle durable labels independently of the relevant hop count.
            let id = String(format: "%04d", ((index * 12 + edges.count) * 223 + 113) % 997)
            edges.append(SampleEdge(id: id, subject: from, predicate: verb, object: to,
                                    text: body, vectors: []))
        }
        for i in 0..<4 { append(nodes[i], predicates[i], nodes[i+1], claims[i]) }
        answer = edges.map(\.id)
        // Alternating sparse and noisy neighborhoods. Shared staff and
        // administrative nodes are real links but irrelevant to this rationale.
        let noise = [
            (0, "on_agenda", "Agenda", "The case appears in the morning agenda."),
            (1, "assigned_to", "Project manager", "The project manager owns this decision."),
            (2, "checked_by", "Reviewer", "A second reader verified the requirement."),
            (3, "filed_in", "Folder", "The evidence was filed with the review notes."),
            (1, "translated_by", "Translator", "The proposal also needs a translation."),
            (2, "tested_in", "Studio", "We checked this requirement at the studio."),
            (0, "billed_to", "Department", "The department agreed to cover expenses."),
            (3, "tagged", "Topic", "This report is part of the quarterly audit.")
        ]
        for (ordinal, verb, category, text) in noise.prefix((index / 6 % 4) * 2 + 2) {
            let slot = privateReviewers ? index : index % 5
            append(nodes[ordinal], verb, "\(category)-\(slot)", text)
        }
        rows = edges
    }
}

/// An evaluation-only reference walk. Uniform restart at the two anchor
/// endpoints, 40 synchronous steps on undirected links with damping 0.85.
/// Rank by total incoming traversal probability and pin the matching
/// document. The production engine does not perform this global scan.
private struct Walk {
    let adjacent: [[Int]]
    let ends: [(Int, Int)]
    let labels: [String]

    init(_ rows: [SampleEdge]) {
        let keys = Set(rows.flatMap { [$0.subject, $0.object] }).sorted()
        let ids = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($0.element, $0.offset) })
        var byNode = Array(repeating: [Int](), count: keys.count)
        var endpoints = [(Int, Int)]()
        for edge in rows {
            let a = ids[edge.subject]!, b = ids[edge.object]!
            byNode[a].append(b)
            byNode[b].append(a)
            endpoints.append((a, b))
        }
        adjacent = byNode
        ends = endpoints
        labels = rows.map(\.id)
    }

    func result(anchor: String) -> [String] {
        let (left, right) = ends[labels.firstIndex(of: anchor)!]
        var reset = [Double](repeating: 0, count: adjacent.count)
        reset[left] = 0.5
        reset[right] = 0.5
        var mass = reset
        for _ in 0..<40 {
            var next = reset.map { $0 * 0.15 }
            for (i, targets) in adjacent.enumerated() {
                let flow = 0.85 * mass[i] / Double(targets.count)
                for j in targets { next[j] += flow }
            }
            mass = next
        }
        let scores = ends.map { a, b in
            mass[a] / Double(adjacent[a].count) + mass[b] / Double(adjacent[b].count)
        }
        let others = labels.indices.filter { labels[$0] != anchor }.sorted {
            scores[$0] != scores[$1] ? scores[$0] > scores[$1] : labels[$0] < labels[$1]
        }
        return [anchor] + others.prefix(9).map { labels[$0] }
    }
}

private struct Coverage {
    var ranks = [[String]]()
    var expected = [[String]]()

    mutating func add(_ ids: [String], expecting answer: [String]) {
        precondition(Set(ids).count == ids.count)
        ranks.append(ids)
        expected.append(answer)
    }

    var result: [String: Any] {
        var out = [String: Any]()
        for k in [5,10] {
            var complete = 0, relevant = 0, last = 0
            for (ids, truth) in zip(ranks, expected) {
                let top = Set(ids.prefix(k))
                let n = top.intersection(truth).count
                relevant += n
                if n == truth.count { complete += 1 }
                if top.contains(truth.last!) { last += 1 }
            }
            out["k\(k)"] = [
                "complete_cases": complete,
                "next_action_found": last,
                "recall": Double(relevant)/Double(expected.reduce(0) { $0 + $1.count }),
                "precision": Double(relevant)/Double(expected.count*k)
            ]
        }
        return out
    }
}

func evaluateConnections(_ engine: Engine, privateReviewers: Bool) throws -> [String: Any] {
    let cases = (0..<48).map { Dossier($0, privateReviewers: privateReviewers) }
    let rows = cases.flatMap(\.rows)
    try engine.call("reset")
    try engine.call("apply", rows: rows)
    try engine.call("compact")
    let stats = try engine.call("stats")
    let walk = Walk(rows)
    let notes = rows.map { Note(title: "Document \($0.id)", body: $0.text) }
    let id = Dictionary(uniqueKeysWithValues: zip(notes.map(\.id), rows.map(\.id)))
    var outcomes = [String: Coverage](), exact = 0, checked = 0
    for item in cases {
        let expected = item.answer
        let old = try RecallSearch.find(item.docket, notes: notes, limit: 10).items
        let ids = old.map { id[$0.citation.noteID]! }
        for hit in old {
            let doc = notes.first { $0.id == hit.citation.noteID }!
            precondition(doc.body.contains(hit.citation.quote))
            checked += 1
        }
        outcomes["RecallSearch", default: Coverage()].add(ids, expecting: expected)
        for hops in [0, 1, 3] {
            let hits = try engine.call("search", query: item.docket, hops: hops, limit: 10).hits!
            precondition(hits.first?.id == expected.first)
            outcomes["BM25_hops\(hops)", default: Coverage()].add(hits.map(\.id), expecting: expected)
            if hops == 0 {
                let reference = walk.result(anchor: hits[0].id)
                outcomes["PPR_reference", default: Coverage()].add(reference, expecting: expected)
            }
        }
        let route = try engine.call("path", hops: 4, start: item.rows[0].subject, end: item.rows[3].object)
        if route.path == expected { exact += 1 }
    }
    precondition(exact == cases.count)
    return ["cases": cases.count, "rows": rows.count, "entities": stats.nodes!,
            "shared_administration": !privateReviewers,
            "verified_legacy_quotes": checked, "exact_labeled_paths": exact,
            "rankings": outcomes.mapValues(\.result)]
}
