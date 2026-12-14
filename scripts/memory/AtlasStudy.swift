import Foundation
import DaymarkCore

/// Opt-in study using an isolated, synthetic workspace. See
/// docs/research/memory-atlas.md for invocation and scope.
@main struct AtlasStudy {
    private static var tick: Double { ProcessInfo.processInfo.systemUptime }

    static func main() throws {
        let size = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 10_000
        guard (160...100_000).contains(size) else { throw DaymarkError("Use 160 to 100,000 records.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try Database(url: directory.appendingPathComponent("Atlas.sqlite"))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements]
        policy.embedding = .init(provider: .off)
        let memory = MemoryService(database: db)
        try memory.configure(policy)
        try populate(db, count: size)
        let start = tick
        let report = try memory.synchronize()
        print("Records", size, "index seconds", String(format: "%.3f", tick - start),
              "Rust bytes", report.index.bytes, "Rust edges", report.index.edges)
        let request = MemoryAtlasRequest()
        let first = try request.read(from: memory)
        guard first.inspected == 160, first.facts.count == 160, let largest = first.groups.first else {
            throw DaymarkError("Unexpected atlas window.")
        }
        let pure = first.groups.filter { group in
            Set(group.facts.map { $0.subject.name.prefix(2) }).count == 1
        }.count
        let components = connectedComponents(first.facts)
        let reversed = MemoryAtlasGroup.partition(first.facts.reversed())
        guard first.groups == reversed else { throw DaymarkError("Unstable community assignment.") }
        print("Components", components, "groups", first.groups.count,
              "groups with one planted subject family", pure,
              "visible nodes", largest.scene(capacity: 9).entities.count)
        var history = request
        history.lens = .history
        var focus = request
        focus.isolate = largest.root.id
        focus.depth = 2

        measure("Connected components") { connectedComponents(first.facts) }
        measure("Partition") { MemoryAtlasGroup.partition(first.facts).count }
        measure("Neighborhood and positions") {
            let scene = largest.scene(capacity: 9)
            return scene.positions().count + scene.strokes(highlighting: scene.facts[0].id).count
        }
        try measure("Authorized timeline") { try memory.timeline(filter: .current, limit: 161).count }
        try measure("Links window") { try request.read(from: memory).groups.count }
        try measure("History window") { try history.read(from: memory).days.count }
        try measure("Two-step window") { try focus.read(from: memory).facts.count }
    }

    private static func populate(_ db: Database, count: Int) throws {
        let epoch = Date(timeIntervalSince1970: 1_700_000_000)
        var index = 0
        try db.transaction {
            func insert(_ a: String, _ b: String) throws {
                try db.save(MemoryEntry(subject: a, predicate: "references", object: b, category: .semantic,
                                        now: epoch.addingTimeInterval(Double(index) * 60)))
                index += 1
            }
            for n in 0..<(count - 160) { try insert("Archive \(n / 7)", "Slip \(n)") }
            // Most recent 160 links. Eight six-node cliques, four leaves
            // apiece and one directed bridge to the next family in the ring.
            for family in 0..<8 {
                func node(_ i: Int) -> String { "G\(family) plate \(i)" }
                for i in 0..<6 {
                    for j in (i + 1)..<6 { try insert(node(i), node(j)) }
                }
                for i in 6..<10 { try insert(node(0), node(i)) }
                try insert(node(5), "G\((family + 1) % 8) plate 0")
            }
        }
    }

    private static func connectedComponents(_ facts: [MemoryFact]) -> Int {
        var adjacency = [String: Set<String>]()
        for fact in facts {
            adjacency[fact.subject.id, default: []].insert(fact.object.id)
            adjacency[fact.object.id, default: []].insert(fact.subject.id)
        }
        var count = 0
        while let first = adjacency.keys.first {
            var pending = [first]
            while let id = pending.popLast() {
                if let peers = adjacency.removeValue(forKey: id) { pending.append(contentsOf: peers) }
            }
            count += 1
        }
        return count
    }

    private static func measure(_ name: String, _ body: () throws -> Int) rethrows {
        let expected = try body()
        var samples = [Double]()
        for _ in 0..<101 {
            let start = tick
            let count = try body()
            samples.append((tick - start) * 1_000)
            precondition(count == expected && count > 0)
        }
        samples.sort()
        print(name, String(format: "p50 %.3f ms  p95 %.3f ms", samples[50], samples[95]))
    }
}
