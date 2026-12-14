import Foundation

/// Temporary queue metadata. No query, claim, quote, generated context,
/// project title or endpoint is serialized here. Cleared on send or stop.
struct AgentMemoryPacket: Codable, Equatable, Sendable {
    let receipt: MemoryReceipt
    let profileID: UUID
    let taskID: UUID
    let scope: String
    let grant: UUID
    let tools: Bool

    /// A second preview of the same source versions must reproduce this
    /// value. Retrieval timestamps, latency and the future run ID may vary.
    var digest: String {
        let versions = receipt.selections.map { MemoryKey.make("v", $0.id, $0.revision) }.joined()
        return MemoryKey.make("session", scope, grant.uuidString, profileID.uuidString, taskID.uuidString,
                              receipt.project?.uuidString ?? "", String(tools), versions)
    }
}

struct AgentMemoryEvidence {
    let suffix: String
    let scan: MemoryScan
    let expires: Date?
}

extension AgentService {
    /// This is a local preview. Automatic means the Mac finds the evidence,
    /// while the person still chooses whether to send the reviewed message.
    /// The standard review method serves every fixed-payload feature.
    public func sessionReview(_ request: AgentRequest, fromTools: Bool = false) async throws -> AgentRequestReview {
        guard let id = request.profileID, let taskID = request.taskID,
              let options = try memoryOptions(profileID: id, taskID: taskID), options.approved,
              let projectID = options.projectID, let revision = options.revision,
              !fromTools || options.allowsTools else {
            throw DaymarkError("Choose a project task and a connection approved for that project in Agents. Tools also need Memory access.")
        }
        // Stay within the retrieval byte limit even for multi-byte scripts.
        let query = String(decoding: request.prompt.agentTrimmed.utf8.prefix(4_093), as: UTF8.self)
        var search = MemoryRequest(query, project: projectID, task: taskID, budget: options.budget, session: true, run: UUID())
        search.recordReceipt = false
        search.allowLocalServer = false
        let original = try database.memoryRead {
            try buildMessage(for: request) { [database] key in
                guard let row = try database.memoryRow(key) else { throw Self.staleMemory }
                search.attachedVersions[key] = MemoryKey.digest(row.data)
                if key.kind == AgentRun.kind {
                    let prior = try row.decode(AgentRun.self)
                    if !prior.summary.isEmpty, prior.output.contains(prior.summary) {
                        search.attachedSummaries.insert(key.id)
                    }
                }
            }
        }
        let engine = MemoryService(database: database, access: .assistant)
        let briefing = try await engine.retrieve(search, expectedPolicy: options.policyRevision)
        let packet = AgentMemoryPacket(receipt: briefing.receipt, profileID: id, taskID: taskID, scope: options.scope,
                                       grant: revision, tools: fromTools)
        return try database.memoryRead {
            try requireGrant(packet, request: request)
            let latest = try review(request)
            guard latest.profile == options.profile, latest.message.utf8.elementsEqual(original.utf8),
                  briefing.facts.allSatisfy({ $0.project == projectID && $0.active(at: Date()) &&
                      $0.trust != .proposal && $0.trust != .speculative }) else { throw Self.staleMemory }
            let message = latest.message + (briefing.context.isEmpty ? "" : "\n\n" + briefing.context)
            return AgentRequestReview(message: message, profile: latest.profile, memory: briefing, packet: packet)
        }
    }

    func requireGrant(_ packet: AgentMemoryPacket, request: AgentRequest, evidence: AgentMemoryEvidence? = nil) throws {
        guard request.profileID == packet.profileID, request.taskID == packet.taskID,
              let option = try memoryOptions(profileID: packet.profileID, taskID: packet.taskID),
              option.approved, option.revision == packet.grant, option.scope == packet.scope,
              option.projectID == packet.receipt.project, packet.receipt.session, packet.receipt.run != nil,
              option.budget.rawValue == packet.receipt.budget,
              !packet.tools || option.allowsTools else { throw Self.staleMemory }
        if let evidence {
            let scope = try MemoryScope(database, access: .assistant)
            guard try MemoryScan(database, scope) == evidence.scan, evidence.expires.map({ Date() < $0 }) ?? true
            else { throw Self.staleMemory }
        }
    }

    /// Rebuild from the reviewed versions, never from a fresh ranking.
    /// Do this outside the workspace write transaction to respect the
    /// catalog → workspace lock order. Check the scan in that transaction.
    func resolveEvidence(_ packet: AgentMemoryPacket, request: AgentRequest,
                         sending: ((String) throws -> Void)? = nil) throws -> AgentMemoryEvidence {
        try requireGrant(packet, request: request)
        return try MemoryService(database: database, access: .assistant).withIndex(write: sending != nil) { store, _, scan in
            let receipt = packet.receipt
            var lines = [String]()
            var expiry: Date?
            for choice in receipt.selections {
                guard let fact = try store.fact(choice.id, project: receipt.project),
                      fact.active(at: Date()),
                      fact.trust != .proposal, fact.trust != .speculative,
                      try store.conflicts(fact) == choice.conflicting,
                      let line = try MemoryContext.checkedLine(fact, choice) else { throw Self.staleMemory }
                if let end = fact.validUntil { expiry = min(expiry ?? end, end) }
                lines.append(line)
            }
            let context = lines.isEmpty ? "" : ([MemoryContext.preamble] + lines).joined(separator: "\n")
            guard MemoryContext.estimate(context.utf8.count) == receipt.estimatedTokens,
                  receipt.estimatedTokens <= receipt.budget else { throw Self.staleMemory }
            let evidence = AgentMemoryEvidence(suffix: context.isEmpty ? "" : "\n\n" + context, scan: scan, expires: expiry)
            if let sending {
                try database.memoryRead {
                    try requireGrant(packet, request: request, evidence: evidence)
                    try sending(evidence.suffix)
                }
                try store.log(receipt)
            }
            return evidence
        }
    }

    /// Inspect only the receipt linked by the actual run. A worker-created
    /// receipt that happens to name this run cannot replace it.
    public func sentBriefing(for runID: UUID) throws -> MemoryBriefing {
        let scope = try MemoryScope(database, access: .desktop)
        guard scope.agentsEnabled, let id = try database.get(AgentRun.self, id: runID)?.memoryReceiptID else {
            throw DaymarkError("No authorized briefing for this run.")
        }
        let memory = MemoryService(database: database)
        let result = try memory.explain(id)
        guard result.receipt.run == runID, result.receipt.session,
              try database.get(AgentRun.self, id: runID)?.memoryReceiptID == id else {
            throw DaymarkError("The briefing for this run is unavailable.")
        }
        return result
    }
}

extension AgentRequestReview {
    /// Narrow a desktop preview without running another search. Unchecking
    /// a source never causes a replacement from below the original cutoff.
    public func excludingMemory(_ hidden: Set<String>) throws -> AgentRequestReview {
        guard !hidden.isEmpty else { return self }
        guard let memory, let packet, !packet.tools,
              hidden.isSubset(of: Set(memory.facts.map(\.id))) else { throw AgentService.staleMemory }
        let old = memory.receipt
        let selected = old.selections.filter { !hidden.contains($0.id) }
        let facts = memory.facts.filter { !hidden.contains($0.id) }
        var lines = [String]()
        for choice in selected {
            guard let fact = facts.first(where: { $0.id == choice.id }) else { throw AgentService.staleMemory }
            lines.append(try MemoryContext.line(fact, choice))
        }
        let context = lines.isEmpty ? "" : ([MemoryContext.preamble] + lines).joined(separator: "\n")
        let receipt = MemoryReceipt(id: old.id, run: old.run, project: old.project, date: old.date, session: old.session,
                                    model: old.model, fallback: old.fallback, budget: old.budget,
                                    estimatedTokens: MemoryContext.estimate(context.utf8.count),
                                    baselineTokens: old.baselineTokens, milliseconds: old.milliseconds, selections: selected)
        let narrowed = AgentMemoryPacket(receipt: receipt, profileID: packet.profileID, taskID: packet.taskID,
                                         scope: packet.scope, grant: packet.grant, tools: packet.tools)
        let base = String(message.dropLast(memory.context.count + 2))
        return AgentRequestReview(message: base + (context.isEmpty ? "" : "\n\n" + context), profile: profile,
                                  memory: .init(receipt: receipt, facts: facts, context: context), packet: narrowed)
    }
}
