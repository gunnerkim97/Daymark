import DaymarkCore
import Foundation

// Only the verification command links DaymarkCore. Create exports using the same
// memory service as the desktop, without opening the user's workspace.
@main struct ExportCheck {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("change-example-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("test.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .statements]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        let project = Project(name: "River Atlas")
        try db.save(project)
        func record(_ subject: String, _ relation: String, _ value: String,
                    _ kind: MemoryClass, _ detail: String) throws -> UUID {
            let entry = try MemoryEntry(subject: subject, predicate: relation, object: value,
                                        category: kind, details: detail, projectID: project.id)
            try service.add(entry)
            return entry.id
        }
        _ = try record("Cover stock", "decided", "Ivory linen", .decision,
                       "The warm surface matched the pencil drawings in the first proof.")
        _ = try record("River Atlas", "has owner", "Min Seo", .semantic, "Min will sign off the final proof.")
        _ = try record("River Atlas", "includes", "Cover stock", .semantic, "The cover has a separate print run.")
        _ = try record("Foldout", "uses", "Blue ink", .semantic, "The water layer needs a single spot color.")
        let absent = try record("Flyer", "has owner", "Jin", .semantic, "A separate volunteer handles the leaflet.")
        let older = try service.export(project: project.id)
        guard let decision = try service.timeline(project: project.id).first(where: { $0.category == .decision }) else {
            throw DaymarkError("Expected a dated selection.")
        }
        try service.correct(decision, object: "Pearl cotton",
                            details: "After the binding test, the fold on the linen cracked. Cotton stayed smooth.")
        _ = try record("Pearl cotton", "supplied by", "한강제지", .semantic, "The samples came in two weights.")
        _ = try record("Foldout", "uses", "Blue ink", .semantic, "Second proof confirms the blue spot plate.")
        _ = try record("River Atlas", "requires", "Foldout", .prospective, "Check both sides before the press check.")
        try db.delete(MemoryEntry.self, id: absent)
        let newer = try service.export(project: project.id)
        guard CommandLine.arguments.count == 2 else { throw DaymarkError("Choose an empty output folder.") }
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        try older.write(to: output.appendingPathComponent("Earlier.jsonl"), options: .withoutOverwriting)
        try newer.write(to: output.appendingPathComponent("Later.jsonl"), options: .withoutOverwriting)
    }
}
