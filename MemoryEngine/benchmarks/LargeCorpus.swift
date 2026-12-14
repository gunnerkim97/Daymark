// A disk-backed exact reference makes it possible to audit a million
// individually embedded sentences without an additional 2 GB Swift heap.
import Accelerate
import CryptoKit
import DaymarkCore
import Foundation

private enum NeighborsCorpus {
    static let groups = ["marketing", "museum", "logistics", "newspaper", "bookstore",
                         "education", "theater", "architecture", "garden", "radio"]
    static func pair(_ i: Int) -> (text: String, query: String) {
        // The original 130,000 combinations repeat after the thirteenth
        // place/time. Add one explicit setting per 130k to keep texts unique.
        let line = Corpus.lines(i)
        let group = groups[i / 130_000]
        return ("In the \(group) project, the " + line.0.dropFirst(4),
                line.1 + " This is for the \(group) project.")
    }
}

private func progress(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func duration(_ start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
}

private struct ReferenceChunks {
    let directory: URL
    let count: Int
    let width: Int
    let batch = 2048

    init(_ engine: Engine, count: Int) throws {
        guard (1024...1_000_000).contains(count) else { throw DaymarkError("Choose 1024 through 1000000 sentences.") }
        self.count = count
        width = engine.model.dimension
        let root: URL
        if let explicit = ProcessInfo.processInfo.environment["DAYMARK_ANN_SCRATCH"] {
            root = URL(fileURLWithPath: explicit, isDirectory: true)
        } else { root = engine.scratch }
        directory = root.appendingPathComponent("ann-v1-en-\(engine.model.revision)-\(width)-\(count)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
    }
    var starts: StrideTo<Int> { stride(from: 0, to: count, by: batch) }
    func length(_ first: Int) -> Int { min(batch, count - first) }
    func file(_ first: Int) -> URL { directory.appendingPathComponent("block-\(first).f32") }

    func make(_ engine: Engine, fromEnd: Bool) throws -> (seconds: Double, fresh: Int) {
        let start = DispatchTime.now().uptimeNanoseconds
        var fresh = 0
        // Two optional encoding processes can work toward each other.
        // Publish a whole checksummed block at once. They may both compute
        // the meeting block, so recheck before publishing that result.
        let blocks = fromEnd ? Array(starts.reversed()) : Array(starts)
        for first in blocks {
            try autoreleasepool {
                if FileManager.default.fileExists(atPath: file(first).path) {
                    try read(first) { _ in () }
                    return
                }
                var bytes = Data(capacity: length(first) * width * MemoryLayout<Float>.stride + 32)
                for index in first..<(first + length(first)) {
                    try autoreleasepool {
                        let vector = try engine.vector(NeighborsCorpus.pair(index).text)
                        vector.withUnsafeBytes { bytes.append(contentsOf: $0) }
                    }
                }
                let digest = SHA256.hash(data: bytes)
                bytes.append(contentsOf: digest)
                if FileManager.default.fileExists(atPath: file(first).path) {
                    try read(first) { _ in () }
                    return
                }
                try bytes.write(to: file(first), options: .atomic)
                fresh += length(first)
                if first % (batch * 10) == 0 || first + length(first) == count {
                    let label = fromEnd ? "Backfill" : "Forward"
                    progress("\(label) encoded \(fresh) new sentences, block \(first) after \(Int(duration(start))) s")
                }
            }
        }
        return (duration(start), fresh)
    }

    func read<T>(_ first: Int, checksum: Bool = true,
                 _ body: (UnsafeBufferPointer<Float>) throws -> T) throws -> T {
        let bytes = try Data(contentsOf: file(first), options: .alwaysMapped)
        let n = length(first) * width
        guard bytes.count == n * 4 + 32,
              !checksum || SHA256.hash(data: bytes.dropLast(32)).elementsEqual(bytes.suffix(32)) else {
            throw DaymarkError("Invalid synthetic reference block at \(first).")
        }
        return try bytes.withUnsafeBytes { raw in
            try body(UnsafeBufferPointer(start: raw.bindMemory(to: Float.self).baseAddress, count: n))
        }
    }
}

func largeStudy(_ engine: Engine, count: Int, encodeOnly: Bool, fromEnd: Bool = false) throws -> [String: Any] {
    let sweeps = encodeOnly ? 1 : try SearchSweep.count()
    let chunks = try ReferenceChunks(engine, count: count)
    let make = try chunks.make(engine, fromEnd: fromEnd)
    var result: [String: Any] = ["count": count, "fresh": make.fresh, "encoding_or_check_s": make.seconds]
    if encodeOnly { return result }
    let ingest = DispatchTime.now().uptimeNanoseconds
    for first in chunks.starts {
        try autoreleasepool {
            let records = try chunks.read(first) { floats in
                (0..<chunks.length(first)).map { offset -> SampleEdge in
                    let index = first + offset
                    let lower = offset * chunks.width
                    let vector = Array(floats[lower..<(lower + chunks.width)])
                    return SampleEdge(id: "e\(index)", subject: "owner\(index/625)",
                                      predicate: "recorded", object: "work\(index)",
                                      text: NeighborsCorpus.pair(index).text, vectors: [vector])
                }
            }
            try engine.call("apply", rows: records)
        }
        if first % (50 * chunks.batch) == 0 {
            progress("Applied \(first + chunks.length(first)) vectors in \(Int(duration(ingest))) s")
        }
    }
    result["apply_s"] = duration(ingest)
    let compact = DispatchTime.now().uptimeNanoseconds
    try engine.call("compact")
    result["compact_s"] = duration(compact)
    let stats = try engine.call("stats")
    guard stats.vectors == count, stats.edges == count, let bytes = stats.bytes else {
        throw DaymarkError("Incomplete synthetic corpus after compaction.")
    }
    result["bytes"] = bytes

    let sample = 64
    let ids = (0..<sample).map { ($0 * 791_783 + 31) % count }
    let matrix = try ids.flatMap { try engine.vector(NeighborsCorpus.pair($0).query) }
    let audit = DispatchTime.now().uptimeNanoseconds
    var reference = [[(id: Int, score: Float)]](repeating: [], count: sample)
    for first in chunks.starts {
        try autoreleasepool {
            try chunks.read(first) { vectors in
                let n = chunks.length(first)
                var product = [Float](repeating: 0, count: sample * n)
                // Score every sentence against every query using Accelerate.
                cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(sample), Int32(n),
                            Int32(chunks.width), 1, matrix, Int32(chunks.width), vectors.baseAddress!,
                            Int32(chunks.width), 0, &product, Int32(n))
                for q in 0..<sample {
                    var top = reference[q]
                    for j in 0..<n {
                        let score = product[q * n + j]
                        if top.count == 10 && score <= top[9].score { continue }
                        let slot = top.firstIndex { $0.score < score } ?? top.endIndex
                        top.insert((id: first + j, score: score), at: slot)
                        if top.count > 10 { top.removeLast() }
                    }
                    reference[q] = top
                }
            }
        }
    }
    result["batch_reference_s"] = duration(audit)
var summaries = [[String: Any]]()
    var firstIDs = [[String]](), firstSelf = [String?]()
    for sweep in 1...sweeps {
        var overlap = 0, sameFirst = 0, selfFirst = 0
        var ann = SearchSweep(), exactSelf = SearchSweep()
        for q in 0..<sample {
            let query = Array(matrix[(q * chunks.width)..<((q + 1) * chunks.width)])
            let hits = try ann.measure(sweeps > 1) {
                try engine.call("search", vector: query, hops: 0, limit: 10).hits ?? []
            }
            let found = Set(hits.map(\.id))
            guard hits.count == 10, found.count == 10 else { throw DaymarkError("Expected ten unique results.") }
            for hit in hits {
                guard let k = Int(hit.id.dropFirst()), (0..<count).contains(k) else {
                    throw DaymarkError("Out of range hit.")
                }
                let item = try chunks.vector(k)
                guard abs(Double(vDSP.dot(item, query)) - hit.semantic) < 0.00001 else {
                    throw DaymarkError("An approximate neighbor did not match the independently calculated cosine.")
                }
            }
            let expected = reference[q].map { "e\($0.id)" }
            overlap += found.intersection(expected).count
            if hits.first?.id == expected.first { sameFirst += 1 }
            let original = try chunks.vector(ids[q])
            let same = try exactSelf.measure(sweeps > 1) {
                try engine.call("search", vector: original, hops: 0, limit: 1).hits?.first
            }
            if same?.id == "e\(ids[q])" { selfFirst += 1 }
            if sweep == 1 {
                firstIDs.append(hits.map(\.id))
                firstSelf.append(same?.id)
            } else if hits.map(\.id) != firstIDs[q] || firstSelf[q] != same?.id {
                throw DaymarkError("Search result order changed at query \(q + 1) on sweep \(sweep).")
            }
        }
        if sweep == 1 {
            result["queries"] = sample
            result["ann_with_ffi"] = ann.percentiles
            result["recall_at_10"] = Double(overlap) / Double(sample * 10)
            result["verified"] = sample * 10
            result["top_one_matches"] = sameFirst
            result["self_first"] = selfFirst
        }
        if sweeps > 1 {
            summaries.append(["sweep": sweep, "ann": ann.diagnostic, "self": exactSelf.diagnostic])
            progress("Sweep \(sweep) checked \(sample * 10) cosines, \(overlap) neighbors and \(selfFirst) self matches.")
        }
    }
    if sweeps > 1 { result["sweeps"] = summaries }
    return result
}

private extension ReferenceChunks {
    func vector(_ i: Int) throws -> [Float] {
        let lower = (i % batch) * width
        return try read(i - i % batch, checksum: false) { Array($0[lower..<(lower + width)]) }
    }
}
