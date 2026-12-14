import Foundation

/// A question against a subset of one recent search. Only the exact excerpts
/// the user checked are eligible. Nothing here can be decoded from a tool call.
public enum MemoryAnswer {
    public static let limit = 8
    public static let questionLimit = 1_200

    public struct Source: Identifiable, Equatable, Sendable {
        public let id: Int
        public let fact: MemoryFact
        public let proof: MemoryEvidence
        public let excerpt: String
        public let conflicting: Bool
        let receiptID: UUID
        let digest: String

        func matches(_ other: Source) -> Bool {
            id == other.id && receiptID == other.receiptID && digest == other.digest &&
                fact.id == other.fact.id && fact.revision == other.fact.revision &&
                proof.id == other.proof.id && conflicting == other.conflicting &&
                excerpt.utf8.elementsEqual(other.excerpt.utf8)
        }
    }

    public static func sources(in briefing: MemoryBriefing) -> [Source] {
        let receipt = briefing.receipt
        return receipt.selections.enumerated().compactMap { index, choice in
            guard let fact = briefing.facts.first(where: { $0.id == choice.id }),
                  let digest = choice.lineDigest, let proof = fact.evidence.first,
                  fact.trust.established || fact.trust == .inference,
                  proof.trust.established || proof.trust == .inference,
                  (1...420).contains(choice.excerptLimit),
                  (try? MemoryContext.checkedLine(fact, choice)) != nil else { return nil }
            let excerpt = String(proof.quote.prefix(choice.excerptLimit))
            guard !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  MemoryScreen.allowed(excerpt), MemoryExtraction.safeText(excerpt) else { return nil }
            return Source(id: index + 1, fact: fact, proof: proof, excerpt: excerpt,
                          conflicting: choice.conflicting, receiptID: receipt.id, digest: digest)
        }
    }

    public struct Request: Sendable {
        public let profile: AgentProfile
        public let question: String
        public let sources: [Source]
        public let message: String
        public let destination: String
        public let payload: String
        public let arguments: String?
        let project: UUID?
        let scope: String
        let profileRevision: String
        let profileSequence: Int64
        let databaseURL: URL
        let databaseID: UInt64
        let claim = MemoryExtraction.Claim()
        public var estimatedTokens: Int { MemoryContext.estimate(message.utf8.count) }
        public var credential: String {
            if profile.provider.isCLI { return "Signed-in client account" }
            return profile.hasKey ? "Saved key for this connection and address" : "No saved API key"
        }
    }

    public struct Citation: Sendable, Identifiable {
        public let source: Source
        public let quote: String
        public var id: Int { source.id }
    }

    public struct Point: Sendable, Identifiable {
        public let id: Int
        public let text: String
        public let citations: [Citation]
    }

    public struct Reply: Sendable {
        public let points: [Point]
        public let discarded: Int
        public let run: AgentRun
        public var insufficient: Bool { points.isEmpty && discarded == 0 }
    }

    static var changed: DaymarkError {
        DaymarkError("Access, evidence or the connection has changed. Run a fresh search to continue.")
    }
}

extension MemoryCatalog {
    /// The receipt alone never grants access. Reconstruct the exact text
    /// under today's project scope, trust, conflict flags and line digests.
    func answerSources(_ sources: [MemoryAnswer.Source], project: UUID?, scope: MemoryScope) throws -> [MemoryAnswer.Source] {
        guard scope.agentsEnabled else { throw DaymarkError("Enable Agents to ask about these sources.") }
        guard let first = sources.first, sources.count <= MemoryAnswer.limit, Set(sources.map(\.id)).count == sources.count else {
            throw DaymarkError("Choose between one and eight different passages.")
        }
        let result = try inspectReceipt(first.receiptID, project: project, scope: scope, budget: .compact)
        let fresh = MemoryAnswer.sources(in: result.remaining)
        return try sources.sorted { $0.id < $1.id }.map { source in
            guard let match = fresh.first(where: { $0.matches(source) }) else { throw MemoryAnswer.changed }
            return match
        }
    }
}

extension MemoryService {
    public func checkAnswerSources(_ sources: [MemoryAnswer.Source], project: UUID?) throws {
        try requireDesktop()
        _ = try withIndex { store, scope, _ in
            try store.answerSources(sources, project: project, scope: scope)
        }
    }

    public func previewAnswer(_ question: String, sources: [MemoryAnswer.Source], project: UUID?,
                              profile: AgentProfile) throws -> MemoryAnswer.Request {
        try requireDesktop()
        try profile.validate()
        let clean = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= MemoryAnswer.questionLimit, clean.utf8.count <= 4_800,
              MemoryExtraction.safeText(clean), MemoryScreen.allowed(clean) else {
            throw DaymarkError("Use a short question without credentials or hidden controls.")
        }
        guard [profile.name, profile.model, profile.endpoint].allSatisfy({ label in
            MemoryExtraction.safeText(label) && !label.contains(where: \.isNewline)
        }) else { throw DaymarkError("Remove hidden controls from the connection name, model or address.") }
        return try withIndex { store, scope, scan in
            let fresh = try store.answerSources(sources, project: project, scope: scope)
            guard let row = try database.memoryRow(.init(profile)),
                  try row.decode(AgentProfile.self) == profile else { throw MemoryAnswer.changed }
            let saved = try row.decode(AgentProfile.self)
            let message = try MemoryAnswer.prompt(question: clean, sources: fresh)
            let transport = try MemoryExtraction.transportDetails(saved, message: message)
            return MemoryAnswer.Request(profile: saved, question: clean, sources: fresh, message: message,
                                        destination: transport.destination, payload: transport.payload, arguments: transport.arguments,
                                        project: project, scope: scope.fingerprint, profileRevision: MemoryKey.digest(row.data),
                                        profileSequence: row.sequence, databaseURL: database.url, databaseID: scan.fileID)
        }
    }

    public func checkAnswerPreview(_ request: MemoryAnswer.Request) throws {
        _ = try request.validate(in: self)
    }
}

extension MemoryAnswer.Request: ReviewedMemoryRequest {
    var kind: ReviewedMemoryKind { .answer }

    func validate(in memory: MemoryService) throws -> MemoryScan {
        try memory.requireDesktop()
        return try memory.withIndex { store, scope, scan in
            _ = try store.answerSources(sources, project: project, scope: scope)
            try authorize(memory.database, scan: scan)
            return scan
        }
    }

    func authorize(_ db: Database, scan: MemoryScan) throws {
        try db.memoryRead {
            let current = try MemoryScope(db, access: .desktop)
            guard db.url == databaseURL, scan.fileID == databaseID, current.fingerprint == scope, current.agentsEnabled,
                  let row = try db.memoryRow(.init(profile)), row.sequence == profileSequence,
                  MemoryKey.digest(row.data) == profileRevision, try MemoryScan(db, current) == scan else {
                throw MemoryAnswer.changed
            }
            let now = Date()
            for source in sources {
                guard source.fact.active(at: now),
                      let raw = try db.memoryRow(source.proof.source),
                      MemoryKey.digest(raw.data) == source.proof.revision else { throw MemoryAnswer.changed }
            }
        }
    }
}
