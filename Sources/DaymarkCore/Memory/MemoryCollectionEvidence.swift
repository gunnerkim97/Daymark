import Foundation

/// A read-only check of the saved source before any replacement. A wording
/// match cannot prove that a claim is still true or its context is unchanged.
public struct MemoryCollectionEvidence: Sendable {
    public enum Match: String, Sendable {
        case present = "Words remain"
        case absent = "No exact match"
        case stored = "Saved only"
        case unavailable = "Not compared"
    }

    public struct Item: Identifiable, Sendable {
        public let id: String
        public let claim: String?
        public let trust: MemoryTrust
        public let location: String?
        /// First exact occurrence on disk. This is a text search, never an
        /// assertion that the old claim still holds in its new context.
        public let firstLine: Int?
        public let quote: String?
        public let match: Match
    }

    public let excerpts: Int
    public let items: [Item]
}

extension MemoryService {
    /// Keep the same authorization, history and project rules as the existing
    /// source inspector. Return at most one literal quotation per relationship.
    public func collectionEvidence(_ plan: MemoryCollection.Plan, file: UUID, limit: Int = 7,
                                   offset: Int = 0) throws -> MemoryCollectionEvidence {
        try requireDesktop()
        try validateCollection(plan)
        guard let row = plan.rows.first(where: { $0.id == file }), let saved = row.saved else {
            throw DaymarkError("Choose a saved file from this review.")
        }
        let key = MemorySourceKey(kind: MemoryFile.kind, id: file)
        let current = try sourceDetail(key, project: plan.projectID, limit: min(limit, 20), offset: offset)
        guard let original = current.file, original.id == file, original.projectID == plan.projectID,
              original.name.utf8.elementsEqual(row.name.utf8), original.text.utf8.elementsEqual(saved.utf8) else {
            throw MemoryCollection.changed
        }
        var items = [MemoryCollectionEvidence.Item]()
        for fact in current.facts {
            try Task.checkCancellation()
            guard fact.project == plan.projectID else { throw MemoryCollection.changed }
            let quote = fact.evidence.first { evidence in
                evidence.source == key && evidence.revision == current.summary.revision &&
                    MemoryExtraction.range(of: evidence.quote, in: saved) != nil
            }
            let status: MemoryCollectionEvidence.Match
            let firstLine: Int?
            if let quote, let incoming = row.incoming {
                let span = MemoryExtraction.range(of: quote.quote, in: incoming)
                firstLine = span.map { Self.line(in: incoming[..<$0.lowerBound]) }
                status = span == nil ? .absent : .present
            } else {
                firstLine = nil
                status = quote == nil ? .unavailable : .stored
            }
            let label: String? = fact.predicate.rawValue == "records" ? nil : fact.statement
            items.append(.init(id: fact.id, claim: label, trust: fact.trust,
                               location: quote?.location, firstLine: firstLine, quote: quote?.quote, match: status))
        }
        try validateCollection(plan)
        return MemoryCollectionEvidence(excerpts: current.summary.count, items: items)
    }

    /// Match the line endings supported by WatchLine and count CRLF once.
    private static func line(in prefix: Substring) -> Int {
        prefix.reduce(into: 1) { if $1.isNewline { $0 += 1 } }
    }
}
