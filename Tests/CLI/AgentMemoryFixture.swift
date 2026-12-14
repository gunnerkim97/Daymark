import DaymarkCore
import Foundation

/// Test-only desktop setup. There is deliberately no CLI command for a
/// worker to authorize its own briefing destination.
@main
struct AgentMemoryFixture {
    static func main() throws {
        guard let path = ProcessInfo.processInfo.environment["DAYMARK_DATABASE"],
              path.hasSuffix("/session-test.sqlite"), !FileManager.default.fileExists(atPath: path),
              CommandLine.arguments.count == 2, let port = UInt16(CommandLine.arguments[1]) else {
            throw DaymarkError("A new temporary workspace and a loopback fixture are required.")
        }
        let database = try Database(url: URL(fileURLWithPath: path))
        let agent = AgentService(database: database)
        let profile = try agent.saveProfile(.init(provider: .llamaCpp, model: "fixture",
                                                 endpoint: "http://127.0.0.1:\(port)/v1"))
        let project = Project(name: "Exhibition")
        var task = WorkItem(title: "Cover design")
        task.projectID = project.id
        try database.save(project)
        try database.save(task)
        // Approve one run in a project outside the tool restriction.
        let other = Project(name: "Press")
        var proof = WorkItem(title: "Check printing")
        proof.projectID = other.id
        var run = AgentRun(title: "Inspect", agent: "Fixture", provider: .omlx)
        run.taskID = proof.id
        run.status = .completed
        run.output = "Canaryiris uses Heliotrope."
        try database.save(other)
        try database.save(proof)
        try database.save(run)
        let memory = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.autoBrief = true
        policy.allowTools = true
        policy.toolProjectID = project.id
        policy.providers = [.projects, .tasks, .statements, .sessions]
        policy.embedding = .init(provider: .off)
        try memory.configure(policy.allow(database.memoryPermission(for: .init(run))))
        try memory.add(MemoryEntry(subject: "Cover", predicate: "decided", object: "Frosted blue",
                                   category: .decision, projectID: project.id))
        guard let options = try agent.memoryOptions(profileID: profile.id, taskID: task.id) else {
            throw DaymarkError("Missing fixture options.")
        }
        try agent.approveBriefings(options)
        let ids = ["profile": profile.id, "project": project.id, "task": task.id, "other": other.id, "proof": proof.id]
        print(String(decoding: try Database.encoder().encode(ids), as: UTF8.self))
    }
}
