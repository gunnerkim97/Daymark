import Foundation

/// A continuation is a new retrieval. Previously selected evidence is useful
/// only if the current ranking independently selects the exact same evidence.
/// In numbered mode only the citation position can change.
public struct MemoryContinuation: Sendable, Equatable {
    public let previous: UUID
    public let briefing: MemoryBriefing
    /// A positive integer means reuse that one-based position in the preceding
    /// context. Zero consumes the next fresh JSON line. Omitted positions fall
    /// out of the working set, even when they are still valid elsewhere.
    public let order: [Int]
    public let dropped: [Int]
    public let context: String
    public let sha256: String
    public let metrics: MemoryReuseMetrics
    public var added: Int { order.count - metrics.reused }

    /// Compact rows are flat, sorted JSON objects. Only rewrite the one
    /// top-level numeric citation between neighboring fields. Quotes inside
    /// a claim or excerpt are escaped. The final digest covers all bytes.
    static func renumber(_ line: String, from old: Int, to new: Int) -> String? {
        guard (1...60).contains(old), (1...60).contains(new) else { return nil }
        if old == new { return line }
        let key = ",\"id\":\"\(old)\",", replacement = ",\"id\":\"\(new)\","
        let pieces = line.components(separatedBy: key)
        guard pieces.count == 2 else { return nil }
        return pieces[0] + replacement + pieces[1]
    }

    private static func reusable(_ line: String, fresh: MemorySelection,
                                 prior: MemorySelection, position: Int) -> Bool {
        guard fresh.revision == prior.revision, fresh.conflicting == prior.conflicting,
              let digest = prior.lineDigest else { return false }
        if let number = fresh.citation {
            guard prior.citation == position,
                  let earlier = renumber(line, from: number, to: position) else { return false }
            return digest == MemoryKey.fingerprint(earlier)
        }
        return prior.citation == nil && digest == MemoryKey.fingerprint(line)
    }

    init(previous: MemoryReceiptCheck, fresh: MemoryBriefing) throws {
        let before = previous.remaining.receipt
        let after = fresh.receipt
        let current = previous.items.filter { $0.status == .current }
        var table = [String: (Int, MemorySelection)]()
        for row in current {
            let stored = before.selections[row.id - 1]
            guard stored.lineDigest != nil, table[stored.id] == nil else { continue }
            table[stored.id] = (row.id, stored)
        }
        var order = [Int]()
        var added = [String]()
        var kept = Set<Int>()
        guard fresh.facts.count == after.selections.count, after.project == before.project,
              before.session == after.session else { throw MemoryRetry.changed }
        for (fact, choice) in zip(fresh.facts, after.selections) {
            guard let line = try MemoryContext.checkedLine(fact, choice), choice.id == fact.id else {
                throw MemoryRetry.changed
            }
            if let (position, earlier) = table[choice.id],
               Self.reusable(line, fresh: choice, prior: earlier, position: position),
               kept.insert(position).inserted {
                order.append(position)
            } else {
                added.append(line)
                order.append(0)
            }
        }
        let discarded = before.selections.indices.map { $0 + 1 }.filter { !kept.contains($0) }
        let partial = added.isEmpty ? "" : ([MemoryContext.preamble] + added).joined(separator: "\n")
        let bytes = partial.utf8.count
        let compact = MemoryReuseMetrics(reused: kept.count, dropped: discarded.count,
                                         incrementalTokens: MemoryContext.estimate(bytes))
        var receipt = after
        receipt.reuse = compact
        self.previous = before.id
        self.order = order
        dropped = discarded
        context = partial
        metrics = compact
        sha256 = MemoryKey.fingerprint(fresh.context)
        briefing = MemoryBriefing(receipt: receipt, facts: fresh.facts, context: fresh.context)
    }

    /// An independent client can do the same operation with the wire fields,
    /// without returning its earlier copy to Daymark.
    public func assemble(from oldContext: String) throws -> String {
        let invalid = DaymarkError("The cached lines do not match. Request a complete briefing.")
        guard oldContext.utf8.count <= 24_000 else { throw invalid }
        let old = oldContext.components(separatedBy: "\n")
        let fresh = context.isEmpty ? [] : context.components(separatedBy: "\n")
        if order.contains(where: { $0 > 0 }), old.first != MemoryContext.preamble { throw invalid }
        var lines = [String]()
        var next = 1
        for slot in order {
            if slot > 0 {
                guard slot < old.count else { throw invalid }
                if briefing.receipt.numberedCitations == true {
                    guard let moved = Self.renumber(old[slot], from: slot, to: lines.count + 1) else { throw invalid }
                    lines.append(moved)
                } else {
                    lines.append(old[slot])
                }
            } else {
                guard next < fresh.count else { throw invalid }
                lines.append(fresh[next])
                next += 1
            }
        }
        let value = lines.isEmpty ? "" : ([MemoryContext.preamble] + lines).joined(separator: "\n")
        guard MemoryKey.fingerprint(value) == sha256 else { throw invalid }
        return value
    }
}

public struct MemoryReuseMetrics: Codable, Equatable, Sendable {
    public let reused: Int
    public let dropped: Int
    public let incrementalTokens: Int
}

extension MemoryService {
    /// Start from the old receipt's actual scope. A missing project argument
    /// must never silently turn a project retrieval into a workspace search.
    /// The request and prior prose are absent from the saved receipt.
    public func resume(_ id: UUID, with request: MemoryRequest) async throws -> MemoryContinuation {
        let incompatible = DaymarkError("Use a receipt from this project and the same kind of briefing.")
        guard access != .assistant, request.run == nil, request.attachedVersions.isEmpty,
              request.attachedSummaries.isEmpty else { throw incompatible }
        let (original, bound): (MemoryReceipt, MemoryScan) = try withIndex { catalog, scope, scan in
            let check = try catalog.inspectReceipt(id, project: request.project, scope: scope, budget: .compact)
            let old = check.remaining.receipt
            guard old.session == request.session, request.task == nil || old.project != nil else { throw incompatible }
            return (old, scan)
        }
        var actual = request
        actual.recordReceipt = false
        actual.project = original.project
        let fresh = try await retrieve(actual, boundTo: bound)
        try Task.checkCancellation()
        return try withIndex(write: request.recordReceipt) { catalog, scope, scan in
            guard scan == bound, fresh.receipt.project == original.project else { throw incompatible }
            let check = try catalog.inspectReceipt(id, project: original.project, scope: scope, budget: .compact)
            guard check.remaining.receipt == original else { throw MemoryRetry.changed }
            let result = try MemoryContinuation(previous: check, fresh: fresh)
            try Task.checkCancellation()
            if request.recordReceipt { try catalog.log(result.briefing.receipt) }
            return result
        }
    }
}
