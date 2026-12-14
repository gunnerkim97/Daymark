import Foundation
import DaymarkCore

/// Synthetic local workspace. The timer around indexing starts after the
/// SQLite fixture commit. Cold-open creates fresh connections in this process.
@main struct WorkspaceScale {
    private static var tick: Double { ProcessInfo.processInfo.systemUptime }
    private static func duration(_ start: Double) -> String { String(format: "%.3f", tick - start) }

    static func main() async throws {
        let rows = Int(CommandLine.arguments.dropFirst().first ?? "") ?? 10_000
        guard (100...150_000).contains(rows) else { throw DaymarkError("Use 100 to 150,000 rows.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Scale.sqlite")
        let db = try Database(url: url)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .tasks, .library]
        policy.embedding = .init(provider: .off)
        policy.allowTools = true
        let service = MemoryService(database: db)
        try service.configure(policy)
        var target = Note(title: "Document check")
        let seedStart = tick
        let projectCount = max(1, rows / 250)
        let projects = (0..<projectCount).map { Project(name: "Collection \($0)") }
        var assigned = [WorkItem]()
        let subjects = ["Renew the paper supplier", "Check the archive", "Translate the labels", "Review a priority",
                        "Rewrite the accessibility guide", "Plan the next meeting", "정기 점검", "안내문 수정"]
        let text = ["Six volunteers approved the new schedule for the early service.",
                    "A faded label made yesterday’s shipment hard to identify. Check the date before tomorrow.",
                    "Keep an extra copy of the planning notes at the studio for the weekend.",
                    "The committee moved the exhibition to a room with more natural light.",
                    "The access team agreed to replace the narrow signs at the entrance.",
                    "After the pilot, reviewers asked for stronger lighting in the reading room.",
                    "비가 내리는 날에는 실내 전시 공간을 먼저 둘러보기로 했다.",
                    "다음 회의에서는 표지판의 문구를 검토하기로 했다."]
        try db.transaction {
            for project in projects { try db.save(project) }
            for i in 0..<(rows / 10) {
                var task = WorkItem(title: "\(subjects[i % subjects.count]) \(i)")
                task.projectID = projects[i % projects.count].id
                task.tags = ["edition-\(i % 26)"]
                if i > 0 && i.isMultiple(of: 4) && i >= projects.count { task.waitsFor = [assigned[i - projects.count].id] }
                if i.isMultiple(of: 3) { task.completedAt = Date(timeIntervalSince1970: Double(1_790_000_000 + i)) }
                try db.save(task)
                assigned.append(task)
            }
            let notes = rows - projects.count - assigned.count
            for i in 0..<notes {
                var note = Note(title: "Field report \(i)", body: text[i % text.count])
                note.taskID = assigned[i % assigned.count].id
                note.createdAt = Date(timeIntervalSince1970: Double(1_790_000_000 + i))
                note.updatedAt = note.createdAt
                if i == notes / 2 { note.body += " Store the KestrelPilot manifest in the red folder."; target = note }
                try db.save(note)
            }
        }
        print("Sources", rows, "fixture seconds", duration(seedStart))
        let mark = tick
        let initial = try service.synchronize()
        print("Index seconds", duration(mark), "edges", initial.index.edges, "nodes", initial.index.nodes, "Rust bytes", initial.index.bytes)
        let open = tick
        let reopened = MemoryService(database: try Database(url: url), access: .tools)
        let first = try await reopened.retrieve(.init("KestrelPilot", budget: .compact))
        print("First briefing seconds", duration(open), "found", first.facts.first?.evidence.first?.source.id == target.id)
        guard first.facts.first?.evidence.first?.source.id == target.id else { throw DaymarkError("Missing exact source.") }
        for query in ["KestrelPilot", "planning notes", "표지판"] {
            var ms = [Double]()
            for _ in 0..<21 {
                let start = tick
                let result = try await reopened.retrieve(.init(query, budget: .compact))
                guard !result.facts.isEmpty && result.receipt.estimatedTokens <= 500 else { throw DaymarkError("Unexpected result.") }
                ms.append((tick - start) * 1000)
            }
            ms.sort()
            print("Warm briefing", query, "p50 ms", ms[10], "p95 ms", ms[19])
        }
        target.body = "Replaced label ZinniaPacket with approval."
        try db.save(target)
        let edited = tick
        let delta = try service.synchronize()
        print("Edit seconds", duration(edited), "sources", delta.changedSources, "facts", delta.changedFacts, "rebuilt", delta.rebuilt)
        let status = tick
        let stats = try service.stats()
        print("Stats seconds", duration(status), "catalog bytes", stats.catalogBytes ?? 0, "selected tokens", stats.estimatedTokens,
              "source estimate", stats.baselineTokens)
        let old = try await reopened.retrieve(.init("KestrelPilot"))
        guard old.facts.isEmpty else { throw DaymarkError("Stale data after edit.") }
    }
}
