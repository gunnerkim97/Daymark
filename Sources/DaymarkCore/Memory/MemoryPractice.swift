import Foundation

/// A live exercise for a new installation. Every run uses a disposable
/// workspace. No caller can pass a database, account, source or endpoint.
public struct MemoryPractice: Sendable {
    public enum Decision: String, CaseIterable, Sendable {
        case later, confirm, reject
    }

    public struct Options: Equatable, Sendable {
        public var korean = false
        public var includeCare = true
        public var decision: Decision = .later
        public init() {}
    }

    public let options: Options
    public let exhibit: String
    public let print: String
    public let care: String
    public let installationQuote: String
    public let careQuote: String
    public let path: [MemoryFact]
    public let initial: MemoryBriefing
    public let proposal: MemoryFact
    public let next: MemoryBriefing
    public var included: Bool { next.facts.contains { $0.id == proposal.id } }

    public static func run(_ options: Options) async throws -> Self {
        try Task.checkCancellation()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DaymarkExample-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Practice.sqlite"))
        let memory = MemoryService(database: db)
        let tools = MemoryService(database: db, access: .tools)
        let language = options.korean
        let show = language ? "강변 전시" : "Riverside"
        let print = language ? "청사진" : "Cyanotype"
        let care = language ? "자외선 차단 유리" : "UV glass"
        let install = language ? "강변 전시에 청사진을 설치합니다." : "The Riverside exhibition features a cyanotype."
        let instructions = language ? "청사진은 자외선 차단 유리로 보호하세요." : "Protect the cyanotype behind UV glass."
        let procedure = language ? "액자 뒷면에 설치일을 적어 두기" : "Write the installation date on the back of the frame"
        let project = Project(name: language ? "미술관" : "Gallery")
        let other = Project(name: "Private edition")
        for item in [project, other] { try db.save(item) }
        let first = try MemoryEntry(subject: show, predicate: "uses", object: print,
                                    category: .decision, details: install, projectID: project.id)
        let second = try MemoryEntry(subject: print, predicate: "requires", object: care,
                                     category: .semantic, details: instructions, projectID: project.id)
        let hidden = try MemoryEntry(subject: show, predicate: "uses", object: "Private edition",
                                     category: .semantic, projectID: other.id)
        for source in [first, second, hidden] { try db.save(source) }
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.projects, .statements]
        policy.allowTools = true
        policy.allowProposals = true
        policy.toolProjectID = project.id
        policy.embedding = .init(provider: .off)
        if !options.includeCare { policy = policy.excluding(.init(second)) }
        try memory.configure(policy)
        try Task.checkCancellation()
        let rows = try tools.timeline(filter: .current)
        guard let entrance = rows.first(where: { $0.subject.name == show }) else {
            throw DaymarkError("Unable to open the example exhibition.")
        }
        var path = [MemoryFact]()
        if let exit = rows.first(where: { $0.object.name == care }) {
            path = try tools.path(from: entrance.subject.id, to: exit.object.id, hops: 2)
        }
        var request = MemoryRequest(show + " " + print, budget: .normal, session: true)
        request.numberedCitations = true
        request.allowLocalServer = false
        let initial = try await tools.retrieve(request)
        try Task.checkCancellation()
        let closed = try tools.finish(session: initial.receipt.id, subject: show, outcomes: [.prospective: procedure])
        guard let item = try memory.timeline(project: project.id, filter: .pending).first(where: {
            $0.method == .worker && $0.evidence.first?.source.id == closed.proposals.first
        }) else { throw DaymarkError("Unable to open the example proposal.") }
        switch options.decision {
        case .later: break
        case .confirm: try memory.review(item, as: .confirm)
        case .reject: try memory.review(item, as: .reject)
        }
        try Task.checkCancellation()
        let next = try await tools.retrieve(request)
        guard initial.receipt.project == project.id, next.receipt.project == project.id,
              (path + initial.facts + next.facts).allSatisfy({ $0.project == project.id }),
              !initial.context.contains("Private edition"), !next.context.contains("Private edition") else {
            throw DaymarkError("This example could not be verified.")
        }
        return Self(options: options, exhibit: show, print: print, care: care, installationQuote: install,
                    careQuote: instructions, path: path, initial: initial, proposal: item, next: next)
    }
}
