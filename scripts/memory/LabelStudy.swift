import Foundation
import DaymarkCore

/// Deliberately place longer parent labels behind shorter lookalikes in
/// BM25. No personal workspace, model, connection or prompt is involved.
@main private struct LabelStudy {
    static func id(_ index: Int) -> UUID {
        UUID(uuidString: "AEC11000-0000-4000-B000-" + String(format: "%012d", index))!
    }

    static func main() async throws {
        let siblings = Int(ProcessInfo.processInfo.environment["DAYMARK_LABEL_COUNT"] ?? "120") ?? 0
        guard (108...10000).contains(siblings) else { throw DaymarkError("Choose 108 to 10,000 sibling labels.") }
        print("Sibling labels", siblings)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try Database(url: folder.appendingPathComponent("Labels.sqlite"))
        let service = MemoryService(database: database)
        let start = Date(timeIntervalSince1970: 1_650_000_000)
        var project = Project(name: "Venues")
        project.id = id(1)
        project.createdAt = start
        var task = WorkItem(title: "Verify reservations")
        task.id = id(2)
        task.projectID = project.id
        task.createdAt = start
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library, .projects, .tasks]
        policy.embedding = .init(provider: .off)
        policy.allowTools = true
        policy.toolProjectID = project.id
        try database.transaction {
            try database.save(project)
            try database.save(task)
            func insert(_ index: Int, _ title: String, _ body: String) throws {
                var note = Note(title: title, body: body)
                note.id = id(index)
                note.createdAt = start.addingTimeInterval(Double(index))
                note.updatedAt = note.createdAt
                note.taskID = task.id
                try database.save(note)
            }
            try insert(3, "Delivery and disposal rules",
                       "An inventory tag CR-51 was placed on the trunk in the reception area for safekeeping at the start of this project.")
            try insert(4, "Stock", "The shorter tag CR_51 is in a filing cabinet.")
            try insert(5, "Archive", "Oak Room depends on Wood Store.")
            try insert(6, "Archive", "Wood Store uses Teak Cabinet.")
            try insert(7, "Archive", "Teak Cabinet is owned by Blue Joinery.")
            for i in 0..<siblings {
                try insert(100 + i, "Kit", String(format: "Tag CR-51-%03d on shelf %d.", i, i))
            }
        }
        try service.configure(policy)
        _ = try service.synchronize()
        let reader = MemoryService(database: try Database(url: database.url), access: .tools)
        let cases: [(String, Set<UUID>)] = [
            ("CR-51", [id(3)]), ("CR_51", [id(4)]), ("CR-51-107", [id(207)]),
            ("CR-51-99999", []), ("Who supplies Oak Room?", [id(5), id(6), id(7)])
        ]
        for (query, expected) in cases {
            var request = MemoryRequest(query, budget: .compact, limit: 6)
            request.recordReceipt = false
            var samples = [Double]()
            var sources = Set<UUID>()
            for i in 0...21 {
                let response = try await reader.retrieve(request)
                guard response.receipt.project == project.id, response.receipt.estimatedTokens <= 500,
                      response.facts.allSatisfy({ $0.project == project.id }) else {
                    throw DaymarkError("Out-of-scope result or budget violation.")
                }
                let ids = Set(response.facts.compactMap { $0.evidence.first?.source.id })
                if i == 0 { sources = ids; continue }
                guard ids == sources else { throw DaymarkError("Source set changed during the study.") }
                samples.append(response.receipt.milliseconds)
            }
            samples.sort()
            print(query, sources == expected ? "exact" : "miss", "sources", sources.count,
                  "required", expected.count, String(format: "p50=%.2f p95=%.2f", samples[10], samples[19]))
            guard sources == expected else { throw DaymarkError("Unexpected sources for ‘\(query)’.") }
        }
    }
}
