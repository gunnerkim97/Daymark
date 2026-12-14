import Foundation

/// Run history stores counts and bounded source labels. Rejected article
/// titles, descriptions, URLs and match reasons exist only in the live preview.
public struct RoutineSourceReport: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let label: String
    public let count: Int
    public var kept = 0
    public var matchedBefore = 0
    public var filtered = 0
    public var duplicates = 0
    public var beyondLimit = 0
    public let issue: String?
}

public struct RoutineFeedItem: Sendable, Codable, Identifiable {
    public enum Decision: String, Sendable, Codable, CaseIterable {
        case keep, excluded, noMatch, otherLanguage, duplicate, known, beyondLimit

        public var label: String {
            switch self {
            case .keep: return "Keep"
            case .excluded: return "Excluded phrase"
            case .noMatch: return "No match"
            case .otherLanguage: return "Language"
            case .duplicate: return "Duplicate"
            case .known: return "Seen before"
            case .beyondLimit: return "Over limit"
            }
        }
    }

    public let id: Int
    public let sourceIndex: Int
    public let article: NoteDigest.Article
    public let decision: Decision
    public let phrase: String?
}

public struct RoutineFeedPreview: Sendable {
    public let reports: [RoutineSourceReport]
    public let items: [RoutineFeedItem]
    public var kept: [RoutineFeedItem] { items.filter { $0.decision == .keep } }
    public var errors: Int { reports.filter { $0.issue != nil }.count }
    public let firstCheck: Bool
    let identifiers: [[String]]
    let links: [String]

    func remember(in job: inout Routine) {
        job.knownEntries = identifiers.first ?? []
        var memory = [String: [String]]()
        for index in job.sources.indices.dropFirst() {
            let key = RoutineFeeds.sourceKey(job.sources[index], action: job.action)
            if !identifiers[index].isEmpty { memory[key] = identifiers[index] }
        }
        job.sourceMemory = memory.isEmpty ? nil : memory
        job.linkMemory = links.isEmpty ? nil : links
    }
}

/// Immutable parsed samples support local refinement. A new source list
/// requires an explicit new fetch. The existing snapshot never writes a record.
public struct RoutineFeedBatch: Sendable {
    struct Capture: Sendable {
        let entries: [RoutineEntry]
        let issue: String?
    }

    let job: Routine
    let captures: [Capture]
    public var sources: [String] { job.sources }
    public var action: RoutineAction { job.action }
    public func predates(_ current: Routine) -> Bool {
        current.latestRunID != job.latestRunID || current.status != job.status
    }

    /// Pass fixture data to inspect real parsing and matching without a request.
    public static func sample(_ draft: Routine, bodies: [Data]) throws -> Self {
        var job = draft
        try job.prepareFeeds(previous: draft)
        guard bodies.count == job.sources.count else { throw DaymarkError("Supply one response per source.") }
        let captures = try bodies.enumerated().map { index, data -> Capture in
            var single = job
            single.source = job.sources[index]
            return Capture(entries: try RoutineFeeds.entries(data, for: single), issue: nil)
        }
        return Self(job: job, captures: captures)
    }

    private static func remember(_ keys: [String], previous: [String]) -> [String] {
        var seen = Set<String>()
        let recent = (keys + previous).filter { seen.insert($0).inserted }
        return Array(recent.prefix(1_500))
    }

    /// Interleave sources in their original order. This makes the latest items
    /// from a quiet source visible even when a busier feed fills the digest.
    public func preview(using rule: RoutineFeedRule? = nil) throws -> RoutineFeedPreview {
        let filter = try (rule ?? job.filters).validated(for: job.action)
        let sourceNames = job.sources
        let prior = sourceNames.indices.map { job.previousIDs(at: $0) }
        let known = prior.map { Set($0) }
        let first = known.allSatisfy(\.isEmpty)
        let cap = min(first ? 20 : 100, filter.maximum)
        let repositories = job.action == .githubStars
        var remembered = Set(job.linkMemory ?? [])
        // A single-source release only remembered item identifiers. Resolve
        // those IDs to current links before interleaving a new first source.
        // Otherwise putting the new source first could replay an old story.
        if job.linkMemory == nil {
            for index in captures.indices where !known[index].isEmpty {
                for entry in captures[index].entries where known[index].contains(entry.id) {
                    if let key = repositories ? entry.id : RoutineFeeds.articleKey(entry.url) {
                        remembered.insert(key)
                    }
                }
            }
        }
        var seen = Set<String>()
        var links = [String]()
        var identifiers = Array(repeating: [String](), count: captures.count)
        var labels = sourceNames.map { RoutineFeeds.label($0, action: job.action) }
        if !repositories {
            let original = labels
            for index in labels.indices where original.filter({ $0 == labels[index] }).count > 1 {
                if let source = URL(string: sourceNames[index]) {
                    labels[index] = String((labels[index] + source.path).prefix(128))
                }
            }
        }
        var reports = captures.indices.map { index in
            RoutineSourceReport(id: index, label: labels[index], count: captures[index].entries.count,
                                issue: captures[index].issue)
        }
        var result = [RoutineFeedItem]()
        var kept = 0
        let matcher = Matcher(filter)
        for row in 0..<(reports.map(\.count).max() ?? 0) {
            for index in captures.indices where captures[index].entries.indices.contains(row) {
                let entry = captures[index].entries[row]
                let link = repositories ? entry.id : RoutineFeeds.articleKey(entry.url)
                let decision: RoutineFeedItem.Decision
                let match = matcher.match(entry)
                if match.0 != .keep {
                    decision = match.0
                    reports[index].filtered += 1
                } else {
                    // Record eligible items only. Widening a filter can recover
                    // stories in the current window that never matched before.
                    identifiers[index].append(entry.id)
                    if let link { links.append(link) }
                    if known[index].contains(entry.id) || link.map(remembered.contains) == true {
                        if let link { seen.insert(link) }
                        decision = .known
                        reports[index].matchedBefore += 1
                    } else if let link, !seen.insert(link).inserted {
                        decision = .duplicate
                        reports[index].duplicates += 1
                    } else if kept >= cap || (known[index].isEmpty && reports[index].kept >= 20) {
                        decision = .beyondLimit
                        reports[index].beyondLimit += 1
                    } else {
                        kept += 1
                        decision = .keep
                        reports[index].kept += 1
                    }
                }
                let address = entry.url.flatMap { url -> String? in
                    guard url.absoluteString.utf8.count <= 4096 else { return nil }
                    return LibraryDocuments.website(url.absoluteString)?.absoluteString
                }
                let name = repositories || sourceNames.count > 1 ? labels[index] : nil
                let article = NoteDigest.Article(title: entry.title, detail: entry.detail, address: address,
                                                 source: name, language: entry.language)
                result.append(.init(id: result.count, sourceIndex: index, article: article,
                                    decision: decision, phrase: match.1))
            }
        }
        let updated = prior.indices.map { Self.remember(identifiers[$0], previous: prior[$0]) }
        return .init(reports: reports, items: result, firstCheck: first, identifiers: updated,
                     links: Self.remember(links, previous: job.linkMemory ?? []))
    }

    private struct Matcher {
        private let include: [(String, String)]
        private let exclude: [(String, String)]
        private let all: Bool
        private let languages: Set<String>

        init(_ rule: RoutineFeedRule) {
            include = rule.include.map { ($0, RoutineFeedRule.folded($0)) }
            exclude = rule.exclude.map { ($0, RoutineFeedRule.folded($0)) }
            all = rule.matchAll
            languages = Set(rule.languages.map(RoutineFeedRule.folded))
        }

        func match(_ entry: RoutineEntry) -> (RoutineFeedItem.Decision, String?) {
            if !languages.isEmpty, !languages.contains(RoutineFeedRule.folded(entry.language ?? "")) {
                return (.otherLanguage, nil)
            }
            if include.isEmpty && exclude.isEmpty { return (.keep, nil) }
            let text = RoutineFeedRule.folded(([entry.title, entry.detail] + entry.topics).joined(separator: "\n"))
            if let muted = exclude.first(where: { text.contains($0.1) }) { return (.excluded, muted.0) }
            if include.isEmpty { return (.keep, nil) }
            if all, let missing = include.first(where: { !text.contains($0.1) }) { return (.noMatch, missing.0) }
            if let kept = include.first(where: { text.contains($0.1) }) { return (.keep, kept.0) }
            return (.noMatch, nil)
        }
    }
}
