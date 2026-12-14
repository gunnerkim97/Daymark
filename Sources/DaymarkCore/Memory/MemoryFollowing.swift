import Foundation

/// The desktop can retain a question only after the user has seen its
/// results. No query is inferred from the agent history or the search log.
/// A baseline holds salted identifiers and content digests, never quotes.
public struct MemoryFollow: Record {
    public static let kind = "memoryFollow"
    public let id: UUID
    public let question: String
    public let project: UUID?
    public let category: MemoryClass?
    public let budget: MemoryBudget
    public let accepted: Date
    public let version: UUID
    fileprivate let scope: String
    fileprivate let semantic: Bool
    fileprivate let baseline: [Stamp]

    fileprivate struct Stamp: Codable, Sendable, Equatable {
        let key: String
        let digest: String
        let conflicting: Bool

        init(fact: MemoryFact, selection: MemorySelection, salt: UUID) throws {
            // Compare complete versions independently of each excerpt's
            // budget. Clipping and reordering alone are not revisions.
            key = MemoryKey.make("k", salt.uuidString, fact.id)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let bytes = try encoder.encode(fact)
            digest = MemoryKey.make("s", salt.uuidString, MemoryKey.digest(bytes))
            conflicting = selection.conflicting
        }
    }
}

public struct MemoryFollowReview: Sendable, Identifiable {
    public enum Difference: String, Sendable, Hashable, CaseIterable {
        case arrived, revised, newConflict, resolved, unchanged, initial
    }
    public enum Reason: Sendable, Equatable {
        case first, settings, question, retrieval
    }
    public struct Row: Sendable, Identifiable {
        public let selection: MemorySelection
        public let fact: MemoryFact
        public let difference: Difference
        public let position: Int
        public let previousPosition: Int?
        public var id: String { fact.id }
    }

    public let id: UUID
    public let previous: MemoryFollow?
    public let question: String
    public let rows: [Row]
    /// Positions only. A missing hit can be a different ranking, an expired
    /// assertion or an unavailable source. Never resurrect the old passage.
    public let left: [Int]
    public let reset: Reason?
    public let briefing: MemoryBriefing
    public var changed: Int { rows.filter { $0.difference != .unchanged && $0.difference != .initial }.count + left.count }
    public var conflicts: Int { rows.filter { $0.selection.conflicting }.count }
    public var nextTransition: Date? { snapshot.upcoming }
    public var model: String? { briefing.receipt.model }
    public var reordered: Int { rows.filter { $0.previousPosition != nil && $0.previousPosition != $0.position }.count }
    fileprivate let next: MemoryFollow
    fileprivate let snapshot: FollowSnapshot
}

private struct FollowSnapshot: Sendable, Equatable {
    let scan: MemoryScan
    let generation: UInt64
    let upcoming: Date?
    let scope: String
    let revision: UUID
}

extension MemoryService {
    /// Get only questions saved explicitly for this exact scope. Nil selects
    /// workspace-wide questions and never includes project-specific ones.
    public func following(project: UUID? = nil) throws -> [MemoryFollow] {
        try requireDesktop()
        return try database.memoryRead {
            _ = try MemoryScope(database, access: .desktop)
            return try database.all(MemoryFollow.self).filter { $0.project == project }.sorted {
                if $0.accepted != $1.accepted { return $0.accepted > $1.accepted }
                return $0.question.localizedStandardCompare($1.question) == .orderedAscending
            }
        }
    }

    /// Recovery and deletion stay available for orphaned projects. Reveals
    /// only user-authored questions and scope IDs, never old search results.
    public func savedFollows() throws -> [MemoryFollow] {
        try requireDesktop()
        return try database.all(MemoryFollow.self)
    }

    public func stopFollowing(_ follow: MemoryFollow) throws {
        try requireDesktop()
        try database.transaction {
            guard try database.get(MemoryFollow.self, id: follow.id) == follow else { throw MemoryRetry.changed }
            try database.delete(MemoryFollow.self, id: follow.id)
        }
    }

    private func followSnapshot(_ store: MemoryCatalog, _ scope: MemoryScope, _ scan: MemoryScan,
                                project: UUID?, previous: MemoryFollow?) throws -> FollowSnapshot {
        guard let state = try store.state(), state.scan == scan else { throw MemoryRetry.changed }
        if let project {
            let source = MemorySourceKey(kind: Project.kind, id: project)
            guard scope.providers.contains(.projects), !scope.policy.exclusions.contains(source),
                  try store.count("SELECT COUNT(*) FROM catalog WHERE origin=? AND occurrences>0", [source.key]) > 0,
                  try database.get(Project.self, id: project) != nil else {
                throw DaymarkError("This project is no longer available in Memory.")
            }
        }
        if let previous {
            guard previous.project == project,
                  try database.get(MemoryFollow.self, id: previous.id) == previous else { throw MemoryRetry.changed }
        }
        return FollowSnapshot(scan: scan, generation: state.generation, upcoming: state.nextChange,
                              scope: scan.scope, revision: scope.policy.revision)
    }

    public func checkFollow(_ question: String, project: UUID? = nil, category: MemoryClass? = nil,
                            budget: MemoryBudget = .normal,
                            replacing previous: MemoryFollow? = nil) async throws -> MemoryFollowReview {
        try requireDesktop()
        let text = MemoryKey.clean(question)
        guard !text.isEmpty, text.utf8.count <= 4096, !text.contains("\0"), MemoryScreen.allowed(text) else {
            throw DaymarkError("Use a short question without credentials or private access details.")
        }
        let id = previous?.id ?? UUID()
        let snapshot = try withIndex { store, scope, scan in
            try followSnapshot(store, scope, scan, project: project, previous: previous)
        }
        var request = MemoryRequest(text, project: project, budget: budget, limit: 32, category: category)
        request.allowLocalServer = false
        request.recordReceipt = false
        let briefing = try await retrieve(request, expectedPolicy: snapshot.revision)
        try Task.checkCancellation()
        guard briefing.receipt.project == project, briefing.receipt.selections.count == briefing.facts.count else {
            throw MemoryRetry.changed
        }
        let reset: MemoryFollowReview.Reason?
        if let previous {
            if previous.scope != snapshot.scope { reset = .settings }
            else if previous.question != text || previous.category != category || previous.budget != budget { reset = .question }
            else if previous.semantic != (briefing.receipt.model != nil) { reset = .retrieval }
            else { reset = nil }
        } else { reset = .first }
        let baseline = reset == nil ? previous?.baseline ?? [] : []
        var positions = [String: Int]()
        for (offset, stamp) in baseline.enumerated() {
            guard positions.updateValue(offset, forKey: stamp.key) == nil else { throw MemoryRetry.changed }
        }
        var rows = [MemoryFollowReview.Row]()
        var stamps = [MemoryFollow.Stamp]()
        for (index, fact) in briefing.facts.enumerated() {
            let selection = briefing.receipt.selections[index]
            guard fact.id == selection.id else { throw MemoryRetry.changed }
            let stamp = try MemoryFollow.Stamp(fact: fact, selection: selection, salt: id)
            let earlier = positions.removeValue(forKey: stamp.key)
            let difference: MemoryFollowReview.Difference
            if let earlier {
                let old = baseline[earlier]
                if stamp.conflicting != old.conflicting { difference = stamp.conflicting ? .newConflict : .resolved }
                else { difference = stamp.digest == old.digest ? .unchanged : .revised }
            } else { difference = reset == nil ? .arrived : .initial }
            stamps.append(stamp)
            rows.append(.init(selection: selection, fact: fact, difference: difference, position: index + 1,
                              previousPosition: earlier.map { $0 + 1 }))
        }
        let left = positions.values.sorted().map { $0 + 1 }
        let next = MemoryFollow(id: id, question: text, project: project, category: category, budget: budget,
                                accepted: MemoryKey.second(Date()), version: UUID(), scope: snapshot.scope,
                                semantic: briefing.receipt.model != nil, baseline: stamps)
        let review = MemoryFollowReview(id: next.version, previous: previous, question: text, rows: rows,
                                        left: left, reset: reset, briefing: briefing, next: next, snapshot: snapshot)
        try validateFollow(review)
        return review
    }

    public func checkFollow(_ saved: MemoryFollow) async throws -> MemoryFollowReview {
        try await checkFollow(saved.question, project: saved.project, category: saved.category,
                              budget: saved.budget, replacing: saved)
    }

    private func checkCurrent(_ review: MemoryFollowReview, store: MemoryCatalog, scope: MemoryScope,
                              scan: MemoryScan) throws {
        let state = try followSnapshot(store, scope, scan, project: review.next.project, previous: review.previous)
        let now = Date()
        guard state == review.snapshot, state.upcoming.map({ $0 > now }) ?? true,
              review.rows.allSatisfy({ $0.fact.active(at: now) }) else { throw MemoryRetry.changed }
    }

    /// Use before opening results held while another question was inspected.
    public func validateFollow(_ review: MemoryFollowReview) throws {
        try requireDesktop()
        try withIndex { store, scope, scan in
            try checkCurrent(review, store: store, scope: scope, scan: scan)
        }
    }

    /// Hold the catalog writer lock through the workspace compare and save.
    /// A second editor, changed authorizations, newly indexed vectors or
    /// clock-driven fact transitions invalidate the exact reviewed snapshot.
    @discardableResult
    public func acceptFollow(_ review: MemoryFollowReview) throws -> MemoryFollow {
        try requireDesktop()
        let saved = review.next
        var committed = false
        do {
            try withIndex(write: true) { store, scope, scan in
                if committed { return }
                try persistFollow(review, store: store, scope: scope, scan: scan)
                committed = true
            }
        } catch {
            // An unrelated workspace writer can invalidate the outer catalog
            // check just after the inner commit. Never replay a committed
            // write, and report success only for this exact saved version.
            guard committed, (try? database.get(MemoryFollow.self, id: saved.id)) == saved else { throw error }
        }
        return saved
    }

    private func persistFollow(_ review: MemoryFollowReview, store: MemoryCatalog, scope: MemoryScope,
                               scan: MemoryScan) throws {
        try database.transaction {
            try authorize(scan)
            try checkCurrent(review, store: store, scope: scope, scan: scan)
            let saved = review.next
            let duplicate = try database.all(MemoryFollow.self).contains {
                ($0.id == saved.id && review.previous == nil) ||
                ($0.id != saved.id && $0.project == saved.project && $0.category == saved.category &&
                 MemoryKey.normalize($0.question) == MemoryKey.normalize(saved.question) && $0.budget == saved.budget)
            }
            guard !duplicate else { throw DaymarkError("You already follow this question. Open its saved copy.") }
            try Task.checkCancellation()
            try database.save(saved)
        }
    }
}
