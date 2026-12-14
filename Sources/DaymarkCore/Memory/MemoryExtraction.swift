import Foundation

/// A desktop-only exchange. No request, permission or unedited reply can be
/// encoded or reconstructed from the agent history. A preview is single use.
public enum MemoryExtraction {
    public static let passageLimit = 6
    public static let byteLimit = 12_000
    public static let resultLimit = 12
    public static let pageLength = 24

    public struct Passage: Sendable, Equatable, Identifiable {
        let observation: MemoryObservation
        public var id: String { observation.id }
        public var evidence: MemoryEvidence { observation.evidence }
        public var bytes: Int { evidence.quote.utf8.count }
        public var selectable: Bool {
            bytes <= MemoryExtraction.byteLimit && MemoryExtraction.safeText(evidence.quote) &&
                MemoryScreen.allowed(evidence.quote)
        }
    }

    public struct Page: Sendable {
        public let source: MemorySourceKey
        public let passages: [Passage]
        public let hasMore: Bool
    }

    public struct Request: Sendable {
        public let profile: AgentProfile
        public let message: String
        public let destination: String
        public let payload: String
        public let arguments: String?
        public let passages: [Passage]
        let anchor: MemoryFact
        let scope: String
        let profileRevision: String
        let profileSequence: Int64
        let databaseURL: URL
        let databaseID: UInt64
        let claim = Claim()

        public var credential: String {
            if profile.provider.isCLI { return "Signed-in client account" }
            return profile.hasKey ? "Saved key for this connection and address" : "No saved API key"
        }
    }

    final class Claim: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func take() throws {
            lock.lock()
            defer { lock.unlock() }
            guard !used else { throw DaymarkError("This preview was already used. Preview a new request.") }
            used = true
        }
    }

    public struct Suggestion: Identifiable, Sendable, Equatable {
        public let id: UUID
        public let passage: Passage
        public let excerpt: String
        public var subject: String
        public var predicate: Predicate
        public var object: String
        public var category: MemoryClass
        public var negated: Bool
    }

    public struct Reply: Sendable {
        public let suggestions: [Suggestion]
        public let discarded: Int
        public let run: AgentRun
        let request: Request
        let runSequence: Int64
    }

    /// These checks are deliberately local. The model sees no existing
    /// entity names, project labels or competing accounts from the index.
    public struct Check: Sendable, Equatable, Identifiable {
        public var id: UUID { suggestion.id }
        public let suggestion: Suggestion
        public let subjectMatch: MemoryEntity?
        public let objectMatch: MemoryEntity?
        public let duplicate: Bool
        public let supports: MemoryFact?
        public let conflicts: [MemoryFact]
        public let competingSuggestions: Bool
        public let issue: String?
        public var eligible: Bool { !duplicate && issue == nil }
        let claimID: String?
    }

    public struct Review: Sendable {
        public let reply: Reply
        public let rows: [Check]

        /// Multiple passages may support one link. That link has one
        /// category, so never let row order silently settle a disagreement.
        public func categoryConflict(keeping selected: Set<UUID>) -> Bool {
            var categories = [String: MemoryClass]()
            for row in rows where selected.contains(row.id) {
                guard let id = row.claimID else { continue }
                if let previous = categories[id], previous != row.suggestion.category { return true }
                categories[id] = row.suggestion.category
            }
            return false
        }
    }

    /// Small, auditable vocabulary shared with the deterministic adapters.
    /// Unconstrained predicates and agent-produced confidence are excluded.
    public enum Predicate: String, CaseIterable, Codable, Sendable {
        case uses, usesStorage = "uses_storage", requires, requiresVersion = "requires_version"
        case dependsOn = "depends_on", worksWith = "works_with", partOf = "part_of", isA = "is_a"
        case reportsTo = "reports_to", hasOwner = "has_owner", basedIn = "is_based_in"
        case prefers, chose, decided, replaces, failedBecause = "failed_because", rejected
        case plansTo = "plans_to", committedTo = "committed_to", hasDeadline = "has_deadline"
        public var label: String { MemoryPredicate(rawValue: rawValue).label }
    }

    static var changed: DaymarkError {
        DaymarkError("The source, access or connection changed. Reopen the current claim to review it.")
    }

    static func checkAccess(_ scope: MemoryScope) throws {
        guard scope.agentsEnabled, scope.providers.contains(.statements) else {
            throw DaymarkError("Enable Agents and select Memory entries in Memory settings to review suggestions.")
        }
    }
}
