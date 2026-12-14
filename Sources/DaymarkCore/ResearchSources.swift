import Foundation

/// Converts user-selected material to plain text without creating browser views or loading resources.
public enum ResearchSources {
    public static let maxTextBytes = 512 * 1024
    public static let maxResponseBytes = 3 * 1024 * 1024
    public static let pdfOrigin = "PDF excerpt"
    public static let paperOrigin = "Crossref record"

    public static func paste(title: String, body: String, source: String = "") throws -> Note {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 300 else { throw DaymarkError("Enter a title up to 300 characters.") }
        guard !value.isEmpty, value.utf8.count <= maxTextBytes else { throw DaymarkError("Paste up to 512 KB of text.") }
        var note = Note(title: name, body: value)
        note.origin = "Pasted text"
        if !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            note.sourceURL = try articleURL(source).absoluteString
        }
        return note
    }

    public static func pages(title: String, filename: String, pages: [(number: Int, text: String)],
                             pageCount: Int) throws -> Note {
        var sections = [String]()
        var size = 0
        for (number, text) in pages {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, number > 0, number <= pageCount else { continue }
            let section = "— Page \(number) —\n\n" + value
            size += section.utf8.count + 2
            guard size <= maxTextBytes else { throw DaymarkError("Choose a shorter page range. Extracted text can be up to 512 KB.") }
            sections.append(section)
        }
        guard !sections.isEmpty else { throw DaymarkError("No selectable text on these pages. Choose a text PDF or paste a passage.") }
        let basename = URL(fileURLWithPath: filename).lastPathComponent
        let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = heading.isEmpty ? URL(fileURLWithPath: basename).deletingPathExtension().lastPathComponent : heading
        let provenance = "\(basename)\nText from \(sections.count) of \(pageCount) pages"
        var note = Note(title: String(name.prefix(300)), body: ([provenance] + sections).joined(separator: "\n\n"))
        note.origin = pdfOrigin
        return note
    }

    public static func articleURL(_ value: String) throws -> URL {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let error = DaymarkError("Use a public HTTPS page without a password, token or custom port.")
        guard raw.utf8.count <= 4096, !raw.contains("\\"), !raw.contains(where: { $0.isWhitespace }),
              var parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              let host = parts.url?.host?.lowercased(), host.contains("."), !host.hasSuffix("."),
              host.utf8.count <= 253, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }),
              let suffix = host.split(separator: ".").last, suffix.first?.isLetter == true,
              !["local","localhost","internal","lan","home","test","invalid","onion","arpa"].contains(String(suffix)) else {
            throw error
        }
        let secrets = ["token", "secret", "session", "signature", "password", "apikey", "api_key", "credential", "auth", "privatekey"]
        for item in parts.queryItems ?? [] {
            let name = item.name.lowercased()
            if name == "key" || name == "sig" || secrets.contains(where: { name.contains($0) }) { throw error }
        }
        parts.fragment = nil
        guard let result = parts.url else { throw error }
        return result
    }

    public static func article(data: Data, url: URL, mime: String = "text/html") throws -> Note {
        let source = try articleURL(url.absoluteString)
        guard data.count <= maxResponseBytes else { throw DaymarkError("The article exceeds 3 MB. Paste the relevant passage instead.") }
        guard ["text/html", "application/xhtml+xml", "text/plain"].contains(mime),
              let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw DaymarkError("Choose a UTF-8 article or plain text page. Use Import PDF for local documents.")
        }
        let content = mime == "text/plain" ? ("", text) : ResearchHTML.read(text)
        let value = content.1.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw DaymarkError("No article text found. Try copying a passage from your browser.") }
        guard value.utf8.count <= maxTextBytes else { throw DaymarkError("Paste an excerpt of 512 KB or less from this article.") }
        let fallback = value.split(whereSeparator: \.isNewline).first.map { String($0.prefix(100)) } ?? source.host ?? "Web article"
        var note = Note(title: content.0.isEmpty ? fallback : String(content.0.prefix(300)), body: value)
        note.sourceURL = source.absoluteString
        note.origin = "Web article"
        return note
    }

    public static func fetchArticle(_ address: String) async throws -> Note {
        let url = try articleURL(address)
        let reply = try await ResearchHTTP.fetch(url, accept: "text/html, application/xhtml+xml, text/plain")
        try Task.checkCancellation()
        return try article(data: reply.body, url: reply.url, mime: reply.mime)
    }
}

/// A small bounded reader for static HTML. It never expands DTDs, executes scripts,
/// resolves external entities or downloads subresources. Prefer the article, then main.
enum ResearchHTML {
    private static let omit: Set<String> = ["script", "style", "noscript", "nav", "footer", "form", "svg", "template", "iframe", "aside", "canvas", "button"]
    private static let breaks: Set<String> = ["p","div","br","li","hr","section","tr","td","article","main","blockquote","figure","figcaption","h1","h2","h3","h4","h5","h6","pre"]
    private static let entities = [
        "amp":"&","lt":"<","gt":">","quot":"\"","apos":"'","nbsp":" ","ndash":"–","mdash":"—","hellip":"…",
        "lsquo":"‘","rsquo":"’","ldquo":"“","rdquo":"”","bull":"•","middot":"·","copy":"©","reg":"®","trade":"™"
    ]

    static func plain(_ string: String) -> String {
        let compact = string.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard compact.contains("&") else { return compact }
        var value = ""
        var cursor = compact.startIndex
        while cursor < compact.endIndex {
            let char = compact[cursor]
            cursor = compact.index(after: cursor)
            if char == "&", let end = compact[cursor...].prefix(14).firstIndex(of: ";") {
                let name = String(compact[cursor..<end])
                if let decoded = entities[name] {
                    value += decoded
                    cursor = compact.index(after: end)
                    continue
                }
                if name.hasPrefix("#") {
                    let hex = name.lowercased().hasPrefix("#x")
                    if let number = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), number >= 32,
                       let scalar = Unicode.Scalar(number) {
                        value.unicodeScalars.append(scalar)
                        cursor = compact.index(after: end)
                        continue
                    }
                }
            }
            value.append(char)
        }
        return value
    }

    static func read(_ text: String) -> (String, String) {
        let bytes = Array(text.utf8)
        var index = 0
        var head = false, title = false, heading = false, skip: String?
        var main = 0, article = 0
        var named = "", h1 = "", line = "", all: [String] = [], primary: [String] = [], articleLines: [String] = []
        func flush() {
            guard !line.isEmpty else { return }
            let value = plain(line)
            line.removeAll(keepingCapacity: true)
            guard !value.isEmpty else { return }
            all.append(value)
            if main > 0 { primary.append(value) }
            if article > 0 { articleLines.append(value) }
        }
        while index < bytes.count {
            let start = index
            while index < bytes.count && bytes[index] != 60 { index += 1 }
            if start < index, skip == nil {
                let fragment = String(decoding: bytes[start..<index], as: UTF8.self)
                if title { named += fragment }
                else if !head {
                    if heading { h1 += fragment }
                    line += fragment
                }
            }
            guard index < bytes.count else { break }
            if bytes[index...].starts(with: [60, 33, 45, 45]) {
                index += 4
                while index < bytes.count && !bytes[index...].starts(with: [45, 45, 62]) { index += 1 }
                index += 3
                continue
            }
            index += 1
            guard index < bytes.count else { break }
            if bytes[index] <= 32 {
                if skip == nil && !head { line += "<" }
                continue
            }
            if skip != nil && bytes[index] != 47 { continue }
            let closing = bytes[index] == 47
            if closing { index += 1 }
            let first = index
            while index < bytes.count, bytes[index] > 32, bytes[index] != 47, bytes[index] != 62 { index += 1 }
            let key = String(decoding: bytes[first..<index].prefix(24), as: UTF8.self).lowercased()
            if let blocked = skip, !(closing && key == blocked) { continue }
            var quote: UInt8?
            while index < bytes.count {
                let b = bytes[index]
                index += 1
                if quote != nil { if quote == b { quote = nil } }
                else if b == 39 || b == 34 { quote = b }
                else if b == 62 { break }
            }
            if skip != nil { skip = nil; continue }
            if !closing && omit.contains(key) {
                if index < 2 || bytes[index - 2] != 47 { skip = key }
                continue
            }
            if breaks.contains(key) { flush() }
            switch key {
            case "head": head = !closing
            case "body": head = false
            case "title": title = !closing
            case "h1": heading = !closing
            case "article": article = max(0, article + (closing ? -1 : 1))
            case "main": main = max(0, main + (closing ? -1 : 1))
            default: break
            }
        }
        flush()
        let body = !articleLines.isEmpty ? articleLines : !primary.isEmpty ? primary : all
        return (plain(named.isEmpty ? h1 : named), body.joined(separator: "\n\n"))
    }
}

enum ResearchHTTP {
    struct Reply: Sendable {
        var body: Data
        var url: URL
        var mime: String
    }

    private final class Policy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            // Avoid taking a user-approved address to a different site automatically.
            guard let dest = request.url, (try? ResearchSources.articleURL(dest.absoluteString)) != nil,
                  dest.host?.lowercased() == task.originalRequest?.url?.host?.lowercased()
            else { completionHandler(nil); return }
            completionHandler(request)
        }
    }
    static func fetch(_ url: URL, accept: String) async throws -> Reply {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: Policy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Daymark/1.0 (personal research client)", forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, let final = http.url else { throw DaymarkError("No response from this source.") }
        switch http.statusCode {
        case 200...299: break
        case 300...399: throw DaymarkError("The page redirects to a different site. Enter the final HTTPS address.")
        case 429: throw DaymarkError("The service needs a break. Try again in a few minutes.")
        default: throw DaymarkError("The source returned HTTP \(http.statusCode). Check the address or paste a passage.")
        }
        let error = DaymarkError("This response exceeds 3 MB. Try a narrower search or paste a passage.")
        guard response.expectedContentLength <= ResearchSources.maxResponseBytes else { throw error }
        var bytes = Data()
        for try await byte in stream {
            guard bytes.count < ResearchSources.maxResponseBytes else { throw error }
            if bytes.count % 16384 == 0 { try Task.checkCancellation() }
            bytes.append(byte)
        }
        return Reply(body: bytes, url: final, mime: response.mimeType ?? "")
    }
}
