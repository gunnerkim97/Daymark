import Foundation

/// Bounded, deterministic checks on already authorized text. A clean result
/// is a lexical signal. It cannot establish entailment or source reliability.
public struct EvidenceCheck: Codable, Sendable, Equatable {
    public let issues: [String]
    public let cautions: [String]
    public let isDirect: Bool
    public var isBlocked: Bool { !issues.isEmpty }
}

public enum EvidenceBridge {
    private struct Request: Encodable {
        let op = "check_evidence"
        let question: String
        let claim: String
        let quotes: [String]
        let passages: [String]
    }

    /// One through eight verbatim quotes, optionally paired with the exact
    /// excerpt each was taken from, in citation order. Include excerpts to
    /// detect a clipped negative or a partial code. This call has no index
    /// path and cannot widen the candidate set or contact a model.
    public static func check(question: String, claim: String, quotes: [String],
                             passages: [String] = []) throws -> EvidenceCheck {
        let input = Request(question: question, claim: claim, quotes: quotes, passages: passages)
        let result = try MemoryLibrary.shared.get().exchange(JSONEncoder().encode(input))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let check = try? decoder.decode(EvidenceCheck.self, from: result),
              !check.isDirect || (check.issues.isEmpty && check.cautions.isEmpty) else {
            throw MemoryEngineFault.interrupted
        }
        return check
    }
}
