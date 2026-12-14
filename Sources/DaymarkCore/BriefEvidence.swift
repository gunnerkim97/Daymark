import Foundation

/// An ephemeral, read-only way to consult a chosen project's Memory while
/// investigating a gap. No excerpt, query, memory ID or receipt is saved.
public struct BriefEvidence: Sendable {
    public struct Match: Identifiable, Sendable {
        public enum Position: Sendable, Equatable {
            case absent, repeated, unique(NSRange)
        }
        public let fact: MemoryFact
        public let evidence: MemoryEvidence
        public let conflicting: Bool
        public let position: Position
        public var id: String { fact.id + "/" + evidence.id }
    }
    public let matches: [Match]
    public let model: String?
    public let expiry: Date?
    fileprivate let scope: Scope

    fileprivate struct Scope: Sendable, Equatable {
        let project: UUID
        let review: UUID
        let revision: UUID
        let requirement: UUID
        let policy: UUID
        let generation: UInt64
        let scan: MemoryScan
        let transition: Date?
    }
}

extension MemoryService {
    /// The project must itself be currently indexed. A removed, hidden or
    /// excluded project is never treated as a workspace-wide search.
    private func briefEvidenceScope(_ reading: BriefReading, requirement: UUID,
                                    project: UUID) throws -> BriefEvidence.Scope {
        try requireDesktop()
        let guardrail = BriefReviewService(database: database)
        guard try guardrail.read(reading.id) == reading, reading.text != nil,
              reading.row(requirement)?.passage == nil, reading.row(requirement) != nil else {
            throw briefReviewChanged
        }
        return try withIndex { store, permissions, scan in
            let source = MemorySourceKey(kind: Project.kind, id: project)
            guard permissions.providers.contains(.projects), !permissions.policy.exclusions.contains(source),
                  let current = try database.get(Project.self, id: project), !current.archived,
                  try store.count("SELECT COUNT(*) FROM catalog WHERE origin=? AND occurrences>0", [source.key]) > 0,
                  let state = try store.state(), state.scan == scan else {
                throw DaymarkError("Choose an active project available in Memory.")
            }
            return BriefEvidence.Scope(project: project, review: reading.id, revision: reading.review.revision,
                                       requirement: requirement, policy: permissions.policy.revision,
                                       generation: state.generation, scan: scan, transition: state.nextChange)
        }
    }

    public func briefEvidence(_ reading: BriefReading, requirement: UUID, query: String,
                              project: UUID) async throws -> BriefEvidence {
        let text = MemoryKey.clean(query)
        guard !text.isEmpty, text.utf8.count <= 4_096, MemoryScreen.allowed(text), let draft = reading.text else {
            throw DaymarkError("Enter a short query without credentials or private access details.")
        }
        let scope = try briefEvidenceScope(reading, requirement: requirement, project: project)
        var request = MemoryRequest(text, project: project, budget: .normal, limit: 10)
        request.allowLocalServer = false
        request.recordReceipt = false
        let response = try await retrieve(request, boundTo: scope.scan, expectedPolicy: scope.policy)
        try Task.checkCancellation()
        guard response.receipt.project == project, response.facts.count == response.receipt.selections.count else {
            throw briefReviewChanged
        }
        let index = BriefIndex(draft)
        var entries = [BriefEvidence.Match]()
        var seen = Set<String>()
        for (fact, result) in zip(response.facts, response.receipt.selections) {
            guard fact.project == project, fact.id == result.id, fact.revision == result.revision else {
                throw briefReviewChanged
            }
            for evidence in fact.evidence where !evidence.quote.isEmpty && seen.insert(evidence.id).inserted {
                let position: BriefEvidence.Match.Position
                if let match = index.match(evidence.quote), BriefText.quote(match.first, in: draft) != nil {
                    position = match.repeated ? .repeated : .unique(match.first)
                } else { position = .absent }
                entries.append(.init(fact: fact, evidence: evidence, conflicting: result.conflicting, position: position))
                break
            }
            if entries.count == 5 { break }
        }
        let output = BriefEvidence(matches: entries, model: response.receipt.model, expiry: scope.transition, scope: scope)
        try validateBriefEvidence(output, reading: reading)
        return output
    }

    public func validateBriefEvidence(_ evidence: BriefEvidence, reading: BriefReading) throws {
        let scope = evidence.scope
        let found = try briefEvidenceScope(reading, requirement: scope.requirement, project: scope.project)
        let current = Date()
        guard found == scope, found.transition.map({ current < $0 }) ?? true,
              evidence.matches.allSatisfy({ $0.fact.active(at: current) }) else {
            throw DaymarkError("The source or the brief changed. Search again to see current evidence.")
        }
    }
}
