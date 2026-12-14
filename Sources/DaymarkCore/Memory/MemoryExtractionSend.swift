import Foundation

enum ReviewedMemoryKind: Sendable {
    case extraction, answer
    func matches(_ run: AgentRun) -> Bool {
        switch self {
        case .extraction: run.memoryExtraction == true && run.memoryAnswer != true
        case .answer: run.memoryAnswer == true && run.memoryExtraction != true
        }
    }

    func summary(success: Bool) -> String {
        switch self {
        case .extraction: success ? "Relationship check finished" : "Couldn’t complete the relationship check"
        case .answer: success ? "Evidence review finished" : "Couldn’t complete the evidence review"
        }
    }
}

protocol ReviewedMemoryRequest: Sendable {
    var profile: AgentProfile { get }
    var message: String { get }
    var kind: ReviewedMemoryKind { get }
    func validate(in memory: MemoryService) throws -> MemoryScan
    func authorize(_ db: Database, scan: MemoryScan) throws
}

extension MemoryExtraction.Request: ReviewedMemoryRequest {
    var kind: ReviewedMemoryKind { .extraction }
    func validate(in memory: MemoryService) throws -> MemoryScan {
        try memory.validateExtraction(self)
    }
}

/// A transport for a single, already-reviewed message. AgentService never
/// constructs a standard request or appends any task, thread or briefing.
struct ReviewedMemoryTransport: AgentTransporting {
    let database: Database
    let id: UUID
    let request: any ReviewedMemoryRequest
    let underlying: any AgentTransporting

    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        try Task.checkCancellation()
        let scan = try request.validate(in: MemoryService(database: database))
        try database.memoryRead {
            try request.authorize(database, scan: scan)
            guard profile == request.profile, message.utf8.elementsEqual(request.message.utf8),
                  let run = try database.get(AgentRun.self, id: id), run.status == .running,
                  request.kind.matches(run), run.profileID == profile.id else { throw CancellationError() }
        }
        try Task.checkCancellation()
        // Provider summaries can contain excerpts. Never relay them.
        return try await underlying.send(profile: request.profile, key: key, message: request.message) { _ in }
    }
}

extension AgentService {
    public func extractRelationships(_ request: MemoryExtraction.Request,
                                     approved: Bool = false) async throws -> MemoryExtraction.Reply {
        guard approved else { throw DaymarkError("Approve this request after reviewing the complete message and destination.") }
        try Task.checkCancellation()
        try request.claim.take()
        let memory = MemoryService(database: database)
        let scan = try memory.validateExtraction(request)
        let profile = request.profile
        let id = try database.transaction {
            try request.authorize(database, scan: scan)
            var run = AgentRun(title: "Memory relationships", agent: profile.name, provider: profile.provider,
                               model: profile.model, request: .init(prompt: "", profileID: profile.id, role: .researcher))
            run.memoryExtraction = true
            run.status = .running
            run.summary = "Checking selected passages"
            run.destination = profile.destination
            run.startedAt = Date()
            run.ownerProcessID = ProcessInfo.processInfo.processIdentifier
            try database.save(run)
            return run.id
        }
        let response: AgentResponse
        do {
            response = try await sendReviewedMemory(request, id: id)
            try Task.checkCancellation()
            try response.usage.validate()
        } catch is CancellationError {
            _ = try? cancel(id)
            throw CancellationError()
        } catch {
            // An error, progress event or provider model name could echo the
            // prompt. Keep those strings out of the agent record and UI.
            _ = try? finishReviewedMemory(id, kind: .extraction, usage: nil, success: false)
            throw DaymarkError("Couldn’t check these passages. Review access and the selected connection before trying again.")
        }

        let result = Result { try MemoryExtraction.decode(response.text, request: request) }
        let authorized = (try? memory.validateExtraction(request)) != nil
        let (run, sequence) = try finishReviewedMemory(id, kind: .extraction, usage: response.usage.priced(using: profile),
                                                  success: authorized && (try? result.get()) != nil)
        guard run.status != .cancelled else { throw CancellationError() }
        try Task.checkCancellation()
        guard authorized else { throw MemoryExtraction.changed }
        let values = try result.get()
        guard run.status == .completed else { throw MemoryExtraction.changed }
        return MemoryExtraction.Reply(suggestions: values.suggestions, discarded: values.discarded, run: run,
                                      request: request, runSequence: sequence)
    }
}
