// Check both query-to-field and field-to-field cosine search through the
// public C ABI. Only the benchmark computes the full reference matrix.
import Accelerate
import Foundation

private func representations(_ index: Int) -> [String] {
    let i = index * 7919 % 10_000
    let role = Corpus.roles[(i / 625) % 16]
    let action = Corpus.actions[(i / 25) % 25]
    let item = Corpus.subjects[i % 25]
    let time = Corpus.times[(i * 7 + i / 7) % Corpus.times.count]
    return [
        Corpus.lines(i).0,
        "A \(role) who worked on the \(item) \(time).",
        "According to the studio notes, the \(role) \(action) the \(item).",
        "The project record for the \(item) lists the \(role) \(time).",
        "The \(role) reported that they \(action) the \(item) \(time)."
    ]
}

private struct Fidelity {
    var times = [Double]()
    var overlap = 0
    var sameFirst = 0
    var cosineVerified = 0
    var secondaryBetter = 0

    mutating func measure(matrix: [[[Float]]], query: [[Float]], exclude: Int? = nil,
                          retrieve: () throws -> [Reply.Hit]) rethrows {
        let start = DispatchTime.now().uptimeNanoseconds
        let hits = try retrieve()
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0)
        let returned = hits.map { Int($0.id)! }
        precondition(Set(returned).count == 10 && returned.count == 10)
        if let exclude { precondition(!returned.contains(exclude)) }

        // Exact maximum over every pair, with relationship-ID tie breaking.
        var scores = Array(repeating: -Float.infinity, count: matrix.count)
        for (i, fields) in matrix.enumerated() where i != exclude {
            var best = -Float.infinity
            for q in query {
                for f in fields { best = max(best, vDSP.dot(q, f)) }
            }
            scores[i] = best
        }
        let reference = scores.indices.sorted {
            scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1]
        }.prefix(10)
        overlap += Set(reference).intersection(returned).count
        if returned.first == reference.first { sameFirst += 1 }
        for (index, hit) in zip(returned, hits) {
            let gap = Double(scores[index]) - hit.semantic
            precondition(abs(gap) < 0.00001, "The reported cosine must be the best full field pair")
            cosineVerified += 1
            if hit.semantic - Double(vDSP.dot(query[0], matrix[index][0])) > 0.00001 {
                secondaryBetter += 1
            }
        }
    }

    var report: [String: Any] {
        ["queries": times.count, "latency": timing(times), "top_one_matches": sameFirst,
         "recall_at_10": Double(overlap) / Double(times.count * 10),
         "returned_at_best_pair_score": cosineVerified,
         "returned_above_primary_pair_score": secondaryBetter]
    }
}

func evaluateFields(_ engine: Engine) throws -> [String: Any] {
    var matrix = [[[Float]]]()
    var batch = [SampleEdge]()
    let count = 1024
    for i in 0..<count {
        try autoreleasepool {
            let text = representations(i)
            let vectors = try text.map(engine.vector)
            matrix.append(vectors)
            batch.append(SampleEdge(id: String(format: "%04d", i), subject: "case\(i)",
                                    predicate: "recorded", object: "source\(i)",
                                    text: text[0], vectors: vectors))
            if batch.count == 128 {
                try engine.call("apply", rows: batch)
                batch.removeAll(keepingCapacity: true)
            }
        }
    }
    try engine.call("compact")
    let stats = try engine.call("stats")
    precondition(stats.edges == count && stats.vectors == count * 5)

    var text = Fidelity(), peers = Fidelity()
    for j in 0..<64 {
        let i = (j * 1397 + 31) % count
        let q = try engine.vector(Corpus.lines(i * 7919 % 10_000).1)
        try text.measure(matrix: matrix, query: [q]) {
            try engine.call("search", vector: q, hops: 0, limit: 10).hits!
        }
        try peers.measure(matrix: matrix, query: matrix[i], exclude: i) {
            try engine.call("neighbors", limit: 10, id: String(format: "%04d", i)).hits!
        }
    }

    // A removed relationship must no longer resolve as an origin or be
    // present as a neighbor, even if it used to win several field pairs.
    let origin = "0001"
    let removed = try engine.call("neighbors", limit: 10, id: origin).hits!.first!.id
    try engine.call("apply", remove: [removed])
    for _ in 0..<2 {
        let invalid = try engine.call("neighbors", limit: 10, id: removed).hits!
        let visible = try engine.call("neighbors", limit: 10, id: origin).hits!
        let after = try engine.call("stats")
        precondition(invalid.isEmpty && !visible.contains { $0.id == removed })
        precondition(after.vectors == (count - 1) * 5)
        try engine.call("compact")
    }
    return ["relationships": count, "vectors": count * 5, "bytes": stats.bytes!,
            "query_to_fields": text.report, "neighbors": peers.report,
            "deleted_all_five_fields": true]
}
