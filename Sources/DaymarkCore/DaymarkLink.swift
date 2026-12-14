import Foundation

/// Links can navigate or prepare a draft for a person to review. A link
/// cannot save, send, schedule a run, call an agent or open a local file.
public enum DaymarkLink: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case task, note, project, question, run, routine, view
    }
    case record(Kind, UUID)
    case clip(UUID, UUID)
    case today
    case planner(Date)
    case capture(String)

    public init(url: URL) throws {
        let issue = DaymarkError("This Daymark link is invalid or unsupported.")
        guard url.absoluteString.utf8.count <= 16_384,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "daymark", let host = parts.host?.lowercased(),
              parts.port == nil, parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.percentEncodedHost?.lowercased() == host else { throw issue }
        let path = parts.percentEncodedPath
        if host == "capture" {
            guard path.isEmpty || path == "/", let query = parts.queryItems, query.count == 1,
                  query.first?.name == "text", let value = query.first?.value,
                  value.utf8.count <= 4_096 else { throw issue }
            self = .capture(try Self.selection(value))
            return
        }
        guard parts.percentEncodedQuery == nil else { throw issue }
        if host == "today", path.isEmpty || path == "/" { self = .today; return }
        guard path.hasPrefix("/"), !path.contains("%") else { throw issue }
        let argument = String(path.dropFirst())
        if host == "clip" {
            let ids = argument.split(separator: "/", omittingEmptySubsequences: false)
            guard ids.count == 2, let recording = UUID(uuidString: String(ids[0])), let clip = UUID(uuidString: String(ids[1])),
                  recording.uuidString.lowercased() == ids[0].lowercased(), clip.uuidString.lowercased() == ids[1].lowercased()
            else { throw issue }
            self = .clip(recording, clip)
        } else if let kind = Kind(rawValue: host), let id = UUID(uuidString: argument),
           id.uuidString.lowercased() == argument.lowercased() {
            self = .record(kind, id)
        } else if host == "planner", let date = TaskCapture.date(argument, calendar: Calendar(identifier: .gregorian)) {
            self = .planner(date)
        } else { throw issue }
    }

    public var address: String {
        switch self {
        case .record(let kind, let id): return "daymark://\(kind.rawValue)/\(id.uuidString.lowercased())"
        case .clip(let recording, let id): return "daymark://clip/\(recording.uuidString.lowercased())/\(id.uuidString.lowercased())"
        case .today: return "daymark://today"
        case .planner(let date):
            return "daymark://planner/" + AgentUsageReport.dayKey(date, calendar: Calendar(identifier: .gregorian))
        case .capture(let text):
            var parts = URLComponents()
            parts.scheme = "daymark"
            parts.host = "capture"
            parts.queryItems = [URLQueryItem(name: "text", value: text)]
            return parts.string ?? ""
        }
    }

    public static func selection(_ raw: String) throws -> String {
        guard raw.utf8.count <= 524_288 else { throw DaymarkError("Select up to 512 KB of text.") }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.unicodeScalars.contains(where: { value in
            value.value < 32 && ![9, 10, 13].contains(value.value)
        }) else { throw DaymarkError("Select plain text or a checklist, then try again.") }
        return text
    }

    public static func note(from raw: String) throws -> Note {
        let text = try selection(raw)
        let first = String(text.prefix(100).prefix(while: { !$0.isNewline }))
        let source = !text.contains(where: \.isWhitespace) ? LibraryDocuments.website(text) : nil
        var note = Note(title: source?.host ?? first, body: text)
        note.origin = "Selection"
        note.sourceURL = source?.absoluteString
        return note
    }
}
