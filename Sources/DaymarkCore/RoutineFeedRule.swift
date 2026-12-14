import Foundation
import CryptoKit

/// All matching happens after downloading the public sources. Filter terms and
/// the other sources on a routine never go into a request.
public struct RoutineFeedRule: Equatable, Codable, Sendable {
    public var include: [String]
    public var exclude: [String]
    public var languages: [String]
    public var matchAll: Bool
    public var maximum: Int

    public init(include: [String] = [], exclude: [String] = [], languages: [String] = [],
                matchAll: Bool = false, maximum: Int = 100) {
        self.include = include
        self.exclude = exclude
        self.languages = languages
        self.matchAll = matchAll
        self.maximum = maximum
    }

    public static func phrases(_ text: String) -> [String] {
        text.split { $0 == "," || $0 == "，" || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }

    public func validated(for action: RoutineAction) throws -> Self {
        func terms(_ raw: [String]) throws -> [String] {
            guard raw.count <= 20 else { throw DaymarkError("Choose up to 20 phrases in each filter.") }
            var result = [String](), seen = Set<String>()
            for text in raw {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, value.count <= 80, value.utf8.count <= 512,
                      !value.contains(where: { $0.isNewline || $0 == "," || $0 == "，" || $0 == "\0" }) else {
                    throw DaymarkError("Use phrases of 1 to 80 characters, separated by commas.")
                }
                if seen.insert(Self.folded(value)).inserted { result.append(value) }
            }
            return result
        }
        guard (1...100).contains(maximum) else { throw DaymarkError("Choose a digest size from 1 to 100.") }
        guard action == .githubStars || languages.isEmpty else {
            throw DaymarkError("Programming languages apply to GitHub stars only.")
        }
        let selected = try terms(include)
        let muted = try terms(exclude)
        let overlap = Set(selected.map(Self.folded)).intersection(muted.map(Self.folded))
        guard overlap.isEmpty else { throw DaymarkError("Remove the phrase that appears in both Keep and Exclude.") }
        return try Self(include: selected, exclude: muted, languages: terms(languages),
                        matchAll: selected.count > 1 && matchAll, maximum: maximum)
    }
}

extension RoutineAction {
    public var readsFeeds: Bool { self == .feed || self == .githubStars }
}

extension Routine {
    public static let sourceLimit = 5

    public var sources: [String] {
        get { [source] + (additionalSources ?? []) }
        set {
            source = newValue.first ?? ""
            additionalSources = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
        }
    }

    public var filters: RoutineFeedRule {
        get { feedRule ?? RoutineFeedRule() }
        set { feedRule = newValue == RoutineFeedRule() ? nil : newValue }
    }

    /// Validate every source before the first request. Cache only a signature as
    /// the memory key, so removing an address also removes it from the record.
    public func checkedSources() throws -> [String] {
        guard action.readsFeeds, sources.count <= Self.sourceLimit else {
            throw DaymarkError("Choose up to five sources in one digest.")
        }
        var seen = Set<String>(), result = [String]()
        for (index, item) in sources.enumerated() {
            var job = self
            job.source = item.trimmingCharacters(in: .whitespacesAndNewlines)
            do { _ = try RoutineFeeds.request(for: job) }
            catch { throw DaymarkError("Source \(index + 1). \(error.localizedDescription)") }
            guard seen.insert(RoutineFeeds.sourceKey(job.source, action: action)).inserted else {
                throw DaymarkError("Source \(index + 1) is already in the list.")
            }
            result.append(job.source)
        }
        return result
    }

    /// Preserve identifiers for unchanged sources across reorder, rule edits,
    /// partial outages and additions. A new source gets its own first check.
    mutating func prepareFeeds(previous: Routine?) throws {
        sourceMemory = nil
        knownEntries = []
        linkMemory = nil
        guard action.readsFeeds else {
            source = ""
            additionalSources = nil
            feedRule = nil
            return
        }
        sources = try checkedSources()
        filters = try filters.validated(for: action)
        guard let previous, previous.action == action else { return }
        let old = previous.sources.map { RoutineFeeds.sourceKey($0, action: action) }
        let current = sources.map { RoutineFeeds.sourceKey($0, action: action) }
        let keep = Set(old).intersection(current)
        guard !keep.isEmpty else { return }
        var memory = previous.sourceMemory ?? [:]
        memory[old[0]] = previous.knownEntries
        knownEntries = memory.removeValue(forKey: current[0]) ?? []
        memory = memory.filter { keep.contains($0.key) }
        if !memory.isEmpty { sourceMemory = memory }
        linkMemory = previous.linkMemory
    }

    func previousIDs(at index: Int) -> [String] {
        if index == 0 { return knownEntries }
        return sourceMemory?[RoutineFeeds.sourceKey(sources[index], action: action)] ?? []
    }
}

extension RoutineFeeds {
    private static func hash(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    static func sourceKey(_ value: String, action: RoutineAction) -> String {
        if action == .githubStars { return hash(value.lowercased()) }
        guard var parts = URLComponents(string: value) else { return hash(value) }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.port == 443 { parts.port = nil }
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return hash(parts.string ?? value)
    }

    /// Exact destination identity. Leave query ordering, product IDs, hash
    /// routes and the displayed URL alone. Only common tracking fields and
    /// ordinary fragments are ignored. Site roots do not identify an article.
    static func articleKey(_ url: URL?) -> String? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.port == 443 && parts.scheme == "https" || parts.port == 80 && parts.scheme == "http" { parts.port = nil }
        if let fragment = parts.fragment, !fragment.hasPrefix("/"), !fragment.hasPrefix("!") { parts.fragment = nil }
        if let query = parts.percentEncodedQuery {
            let kept = query.split(separator: "&").filter { field in
                let key = String(field.prefix { $0 != "=" }).lowercased()
                return !(key.hasPrefix("utm_") || key == "gclid" || key == "fbclid")
            }
            parts.percentEncodedQuery = kept.isEmpty ? nil : kept.joined(separator: "&")
        }
        guard parts.path.count > 1 || parts.query != nil || parts.fragment != nil else { return nil }
        return parts.string.map(hash)
    }

    static func label(_ source: String, action: RoutineAction) -> String {
        let value = action == .githubStars ? "@\(source)" : (URL(string: source)?.host ?? "Feed")
        return String(value.prefix(128))
    }
}
