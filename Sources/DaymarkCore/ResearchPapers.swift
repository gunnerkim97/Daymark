import Foundation

/// Public bibliographic records. A citation alone is never presented as article text.
public struct ResearchPaper: Equatable, Sendable, Identifiable {
    public var id: String { doi }
    public let doi: String
    public let title: String
    public let authors: String
    public let journal: String
    public let year: Int?
    public let url: URL

    public var attribution: String {
        [authors, journal, year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public var source: Note {
        var note = Note(title: title, body: [title, attribution, "DOI " + doi, "Bibliographic metadata from Crossref. Full text has not been imported."].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        note.origin = ResearchSources.paperOrigin
        note.sourceURL = url.absoluteString
        return note
    }

    public static func endpoint(for query: String) throws -> URL {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 250, var parts = URLComponents(string: "https://api.crossref.org/works") else {
            throw DaymarkError("Enter a search of up to 250 characters.")
        }
        parts.queryItems = [
            URLQueryItem(name: "query.bibliographic", value: text),
            URLQueryItem(name: "rows", value: "8"),
            URLQueryItem(name: "select", value: "DOI,title,author,container-title,issued")
        ]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw DaymarkError("This search couldn’t be encoded.") }
        return url
    }

    public static func parse(_ data: Data) throws -> [ResearchPaper] {
        guard data.count <= ResearchSources.maxResponseBytes,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["message"] as? [String: Any],
              let items = message["items"] as? [[String: Any]] else {
            throw DaymarkError("Crossref returned an unreadable result. Please try again later.")
        }
        var seen = Set<String>()
        func plain(_ value: String) -> String {
            let short = String(value.prefix(1200))
            let cleaned = short.contains("<") ? ResearchHTML.read(short).1 : short
            return String(ResearchHTML.plain(cleaned).prefix(300))
        }
        return items.prefix(8).compactMap { entry in
            guard let doi = entry["DOI"] as? String, doi.hasPrefix("10."), doi.contains("/"),
                  doi.utf8.count <= 500, !doi.contains(where: { $0.isWhitespace }),
                  let title = (entry["title"] as? [String])?.first, !plain(title).isEmpty,
                  var parts = URLComponents(string: "https://doi.org") else { return nil }
            parts.path = "/" + doi
            guard let url = parts.url, seen.insert(doi.lowercased()).inserted else { return nil }
            let people = entry["author"] as? [[String: Any]] ?? []
            var authors = people.prefix(3).map { author in
                let name = [author["given"] as? String, author["family"] as? String].compactMap { $0 }.joined(separator: " ")
                return plain(name.isEmpty ? author["name"] as? String ?? "" : name)
            }.filter { !$0.isEmpty }.joined(separator: ", ")
            if people.count > 3 && !authors.isEmpty { authors += " et al." }
            let issued = entry["issued"] as? [String: Any]
            let year = (issued?["date-parts"] as? [[Int]])?.first?.first
            let journal = plain((entry["container-title"] as? [String])?.first ?? "")
            return ResearchPaper(doi: doi, title: plain(title), authors: authors, journal: journal, year: year, url: url)
        }
    }
}

/// The public Crossref search pool allows one concurrent search and one request per second.
public actor ResearchCatalog {
    public static let shared = ResearchCatalog()
    private var busy = false
    private var earliest = Date.distantPast
    private var cache = [URL: (Date, [ResearchPaper])]()
    public func search(_ query: String) async throws -> [ResearchPaper] {
        let url = try ResearchPaper.endpoint(for: query)
        if let (timestamp, papers) = cache[url], Date().timeIntervalSince(timestamp) < 300 { return papers }
        guard !busy, earliest <= Date() else { throw DaymarkError("Give Crossref a moment before the next search.") }
        busy = true
        earliest = Date().addingTimeInterval(1.1)
        defer { busy = false }
        let response = try await ResearchHTTP.fetch(url, accept: "application/json")
        let result = try ResearchPaper.parse(response.body)
        if cache.count >= 12, let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) { cache.removeValue(forKey: oldest.key) }
        cache[url] = (Date(), result)
        return result
    }
}
