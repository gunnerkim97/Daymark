import Foundation

/// Values captured at run time. A later task edit must not rewrite the day's report.
public enum NoteDigest: Codable, Equatable, Sendable {
    case tasks(groups: [Group], plannedMinutes: Int?)
    case reading(articles: [Article], repositories: Bool, firstRun: Bool)

    public struct Group: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case planned, deadlines, finished, remaining, tomorrow

            public var title: String {
                switch self {
                case .planned: return "Today’s plan"
                case .deadlines: return "Other tasks due"
                case .finished: return "Finished today"
                case .remaining: return "Still open today"
                case .tomorrow: return "Tomorrow"
                }
            }

            public var empty: String {
                switch self {
                case .planned: return "No open tasks scheduled for today."
                case .deadlines: return "No other tasks due."
                case .finished: return "No completed tasks recorded today."
                case .remaining: return "Nothing left on today’s list."
                case .tomorrow: return "No tasks planned yet."
                }
            }
        }
        public let kind: Kind
        public let rows: [Row]
        public let count: Int
    }

    public struct Row: Codable, Equatable, Sendable {
        public enum Status: String, Codable, Sendable {
            case open, finished, dueToday, overdue
        }

        public let taskID: UUID
        public let title: String
        public let status: Status
        public let minute: Int?
        public let duration: Int?
    }

    public struct Article: Codable, Equatable, Sendable {
        public let title: String
        public let detail: String
        let address: String?
        public internal(set) var source: String?
        public internal(set) var language: String?

        // Validate again after decoding an archive. Only these URLs become links.
        public var website: URL? {
            guard let address, address.utf8.count <= 4096 else { return nil }
            return LibraryDocuments.website(address)
        }
    }

    /// Imports may include a snapshot. Only accept the two task layouts and
    /// bounded feed data that can be produced by a routine.
    public var isValid: Bool {
        switch self {
        case let .tasks(groups, minutes):
            let expected: [Group.Kind] = minutes == nil ? [.finished, .remaining, .tomorrow] : [.planned, .deadlines]
            guard groups.map(\.kind) == expected, (minutes ?? 0) >= 0 else { return false }
            var seen = Set<UUID>()
            for group in groups {
                guard group.count >= 0, group.rows.count == min(100, group.count) else { return false }
                for row in group.rows {
                    guard seen.insert(row.taskID).inserted, row.title.count <= 300,
                          (row.status == .finished) == (group.kind == .finished),
                          (0..<1440).contains(row.minute ?? 0), (0...1440).contains(row.duration ?? 0) else { return false }
                }
            }
            return true
        case let .reading(articles, _, firstRun):
            return (1...(firstRun ? 20 : 100)).contains(articles.count) && articles.allSatisfy {
                $0.title.count <= 240 && $0.detail.count <= 320 && ($0.address == nil || $0.website != nil)
                    && ($0.source?.count ?? 0) <= 128 && ($0.language?.count ?? 0) <= 60
            }
        }
    }

    public var summary: String {
        switch self {
        case let .tasks(groups, minutes):
            let counts = groups.map(\.count)
            if let minutes, counts.count == 2 {
                let noun = counts[1] == 1 ? "task" : "tasks"
                return "\(counts[0]) planned for \(minutes) min. \(counts[1]) other \(noun) due."
            }
            guard counts.count == 3 else { return "" }
            return "\(counts[0]) finished, \(counts[1]) still open and \(counts[2]) planned for tomorrow."
        case let .reading(articles, repositories, firstRun):
            let noun = repositories ? (articles.count == 1 ? "repository" : "repositories")
                : (articles.count == 1 ? "headline" : "headlines")
            return "Saved \(articles.count) " + (firstRun ? "recent " : "new ") + noun
        }
    }

    /// A stable, human-readable representation for the editor, search and export.
    public var markdown: String {
        switch self {
        case let .tasks(groups, plannedMinutes):
            return groups.map { group in
                var parts = ["## \(group.kind.title) (\(group.count))"]
                if group.kind == .planned, let plannedMinutes {
                    parts.append("**\(plannedMinutes) min** scheduled")
                }
                if group.rows.isEmpty { parts.append(group.kind.empty) }
                for (index, row) in group.rows.enumerated() {
                    var line = "\(index + 1). "
                    if let minute = row.minute {
                        line += String(format: "**%02d:%02d** ", minute / 60, minute % 60)
                    }
                    line += Self.literal(row.title)
                    switch row.status {
                    case .overdue: line += " **Overdue**"
                    case .dueToday: line += " **Due today**"
                    case .open, .finished: break
                    }
                    if let duration = row.duration { line += " *(\(duration) min)*" }
                    parts.append(line)
                }
                if group.count > group.rows.count { parts.append("Showing the first \(group.rows.count) tasks.") }
                return parts.joined(separator: "\n\n")
            }.joined(separator: "\n\n")
        case let .reading(articles, repositories, firstRun):
            let title = repositories ? "repositories" : "headlines"
            var parts = ["## \(firstRun ? "Recent" : "New") \(title) (\(articles.count))"]
            for article in articles {
                let label = Self.literal(article.title)
                if let url = article.website {
                    let address = url.absoluteString.replacingOccurrences(of: "(", with: "%28")
                        .replacingOccurrences(of: ")", with: "%29")
                    parts.append("### [\(label)](\(address))")
                } else {
                    parts.append("### \(label)")
                }
                if let source = article.source { parts.append("*From \(Self.literal(source))*") }
                if let language = article.language { parts.append("*Language*  " + Self.literal(language)) }
                if !article.detail.isEmpty { parts.append(Self.literal(article.detail)) }
            }
            return parts.joined(separator: "\n\n")
        }
    }

    /// Keep imported prose inside a single paragraph, without injecting Markdown
    /// links, note graph edges, headings or inline formatting.
    private static func literal(_ text: String) -> String {
        var result = ""
        for character in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") {
            if "\\*_[]`<>#~".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }
}

public extension Note {
    /// Never substitute a generated view for edited, legacy or mismatched content.
    var displayDigest: NoteDigest? {
        guard let digest, digest.isValid, body == digest.markdown else { return nil }
        return digest
    }
}
