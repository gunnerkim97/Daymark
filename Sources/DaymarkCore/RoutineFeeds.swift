import Foundation
import CryptoKit

struct RoutineEntry: Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
    let url: URL?
    let language: String?
    let topics: [String]

    init(key: String, title: String, detail: String, url: URL?, language: String? = nil, topics: [String] = []) {
        id = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
        self.title = String(title.prefix(240))
        self.detail = String(detail.prefix(320))
        self.url = url
        let name = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.language = name.isEmpty ? nil : String(name.prefix(60))
        self.topics = topics.prefix(30).map { String($0.prefix(100)) }
    }
}

enum RoutineFeeds {
    static let limit = 3 * 1_048_576

    static func address(_ value: String) -> URL? {
        guard let url = LibraryDocuments.website(value), url.scheme?.lowercased() == "https",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.fragment == nil, value.utf8.count <= 4096 else { return nil }
        let fields = ["token", "api_key", "apikey", "key", "access_token", "signature", "password", "auth"]
        guard !(parts.queryItems ?? []).contains(where: { fields.contains($0.name.lowercased()) }) else { return nil }
        return url
    }

    static func request(for routine: Routine) throws -> URLRequest {
        let url: URL
        switch routine.action {
        case .feed:
            guard let checked = address(routine.source) else {
                throw DaymarkError("Use a public HTTPS feed address without passwords or access tokens.")
            }
            url = checked
        case .githubStars:
            guard routine.source.range(of: #"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$"#,
                                       options: .regularExpression) != nil,
                  let endpoint = URL(string: "https://api.github.com/users/\(routine.source)/starred?sort=created&direction=desc&per_page=100")
            else { throw DaymarkError("Enter a GitHub username, without @ or a profile URL.") }
            url = endpoint
        default: throw DaymarkError("This routine has no feed.")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Daymark/1.0", forHTTPHeaderField: "User-Agent")
        if routine.action == .githubStars {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        } else {
            request.setValue("application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.1",
                             forHTTPHeaderField: "Accept")
        }
        return request
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, RoutineFeeds.address(url.absoluteString) != nil else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    static func fetch(_ request: URLRequest) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 35
        let session = URLSession(configuration: configuration, delegate: Redirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw DaymarkError("No HTTP response from the source.") }
        guard (200...299).contains(http.statusCode) else {
            switch http.statusCode {
            case 403, 429: throw DaymarkError("Access limited (HTTP \(http.statusCode)). Check that the source is public or try a longer interval.")
            case 404: throw DaymarkError("Source not found (HTTP 404). Check the address or username.")
            default: throw DaymarkError("The source returned HTTP \(http.statusCode). Check the address and try again.")
            }
        }
        let tooLarge = DaymarkError("The response exceeds 3 MB. Use a smaller feed.")
        guard response.expectedContentLength <= limit else { throw tooLarge }
        var body = Data()
        for try await byte in stream {
            guard body.count < limit else { throw tooLarge }
            body.append(byte)
        }
        return body
    }

    static func entries(_ data: Data, for routine: Routine) throws -> [RoutineEntry] {
        guard data.count <= limit else { throw DaymarkError("The response exceeds 3 MB.") }
        let records: [RoutineEntry]
        if routine.action == .githubStars {
            struct Repository: Decodable {
                let id: Int64
                let full_name: String
                let description: String?
                let html_url: String
                let language: String?
                let topics: [String]?
            }
            guard let repos = try? JSONDecoder().decode([Repository].self, from: data) else {
                throw DaymarkError("GitHub returned an unreadable repository list.")
            }
            records = repos.prefix(100).map {
                RoutineEntry(key: "repository:\($0.id)", title: $0.full_name,
                             detail: $0.description ?? "", url: LibraryDocuments.website($0.html_url),
                             language: $0.language, topics: $0.topics ?? [])
            }
        } else {
            let parser = RoutineXML(baseURL: try request(for: routine).url)
            records = try parser.parse(data)
        }
        var seen = Set<String>()
        return records.filter { seen.insert($0.id).inserted }
    }
}

private final class RoutineXML: NSObject, XMLParserDelegate {
    private let baseURL: URL?
    private var entries: [RoutineEntry] = []
    private var root = ""
    private var path = [String]()
    private var itemDepth = 0
    private var fields = [String: String]()
    private var alternate = ""
    private var failed = false

    init(baseURL: URL?) { self.baseURL = baseURL }

    func parse(_ data: Data) throws -> [RoutineEntry] {
        let text = String(decoding: data, as: UTF8.self)
        guard !data.contains(0), !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY") else {
            throw DaymarkError("Use a UTF-8 XML feed without DTD or entity declarations.")
        }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), !failed, ["rss", "feed", "rdf"].contains(root) else {
            throw DaymarkError("Could not read RSS or Atom. Check that the address points to a feed.")
        }
        return entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.lowercased()
        if path.isEmpty { root = name }
        path.append(name)
        if path.count > 64 { failed = true; parser.abortParsing(); return }
        guard entries.count < 100 else { return }
        if itemDepth == 0, name == "item" || name == "entry" {
            itemDepth = path.count
            fields = [:]
            alternate = ""
        } else if itemDepth > 0, path.count == itemDepth + 1, name == "link",
                  (attributeDict["rel"] ?? "alternate").lowercased() == "alternate",
                  let href = attributeDict["href"], alternate.isEmpty {
            alternate = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard itemDepth > 0, path.count > itemDepth else { return }
        let name = path[itemDepth]
        guard ["id", "guid", "link", "title", "summary", "description", "content"].contains(name),
              (fields[name]?.utf8.count ?? 0) < 4096 else { return }
        fields[name, default: ""] += string.prefix(4096)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { if !path.isEmpty { path.removeLast() } }
        guard itemDepth > 0, path.count == itemDepth else { return }
        itemDepth = 0
        let link = (alternate.isEmpty ? fields["link"] ?? "" : alternate).trimmingCharacters(in: .whitespacesAndNewlines)
        let url = link.isEmpty ? nil : LibraryDocuments.website(URL(string: link, relativeTo: baseURL)?.absoluteURL.absoluteString)
        func clean(_ value: String?) -> String {
            (value ?? "").replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let title = clean(fields["title"])
        let detail = clean(fields["summary"] ?? fields["description"] ?? fields["content"])
        guard !title.isEmpty || !detail.isEmpty || url != nil else { return }
        let guid = (fields["guid"] ?? fields["id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let key = !guid.isEmpty ? guid : (url?.absoluteString ?? title + "\n" + detail)
        let headline = title.isEmpty ? String(detail.prefix(120)) : title
        entries.append(RoutineEntry(key: key, title: headline.isEmpty ? (url?.absoluteString ?? "Untitled") : headline,
                                    detail: title.isEmpty ? "" : detail, url: url))
    }
}
