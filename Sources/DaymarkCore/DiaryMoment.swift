import Foundation
import CryptoKit

/// A fact has a single owner and a precisely bounded, reviewable excerpt.
/// The connection to today's work is a local display hint, never a payload field.
public struct DiaryMoment: Equatable, Identifiable, Sendable {
    public let link: DiaryLink
    public let text: String
    public let time: String?
    public let seconds: Int?
    public let shortened: Bool
    public internal(set) var reason: String?
    public var id: String { link.id }
    public var kind: DiaryLink.Kind { link.kind }
    public var dayKey: String { link.dayKey }

    public var label: String {
        switch kind {
        case .completed: return "Completed"
        case .planned: return "Planned"
        case .focus: return "Focus"
        case .intention: return "Intention"
        case .highlight: return "Highlight"
        case .nextStep: return "Next step"
        case .entry: return "Diary"
        }
    }

    public var duration: String? {
        guard let seconds else { return nil }
        if seconds < 60 { return "\(seconds) sec" }
        let minutes = seconds / 60
        return seconds % 60 == 0 ? "\(minutes) min" : "\(minutes) min \(seconds % 60) sec"
    }

    /// Prefixes stay on a whole-character boundary even with joined emoji.
    private init?(kind: DiaryLink.Kind, sourceID: UUID, dayKey: String, value: String,
                  time: String? = nil, seconds: Int? = nil, revision: UUID? = nil) {
        let limit = kind == .entry ? 500 : 300
        let full = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !full.isEmpty else { return nil }
        var excerpt = ""
        var count = 0
        for character in full.prefix(limit) {
            count += character.utf8.count
            if count > 2_500 { break }
            excerpt.append(character)
        }
        guard !excerpt.isEmpty else { return nil }
        shortened = excerpt.utf8.count < full.utf8.count
        text = shortened ? excerpt + "…" : excerpt
        self.time = time
        self.seconds = seconds
        let fields = [kind.rawValue, sourceID.uuidString, dayKey, time ?? "",
                      seconds.map(String.init) ?? "", revision?.uuidString ?? "", full]
        let bytes = fields.map { "\($0.utf8.count)#\($0)" }.joined()
        let fingerprint = Data(SHA256.hash(data: Data(bytes.utf8))).map { String(format: "%02x", $0) }.joined()
        link = DiaryLink(kind: kind, sourceID: sourceID, dayKey: dayKey, fingerprint: fingerprint)
    }

    private static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    private static func clock(_ instant: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        return clock((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    public init?(task: WorkItem, calendar: Calendar = .current) {
        if let completion = task.completedAt {
            self.init(kind: .completed, sourceID: task.id, dayKey: DiaryDay.key(completion, calendar: calendar),
                      value: task.title, time: Self.clock(completion, calendar: calendar))
        } else if let day = task.day {
            self.init(kind: .planned, sourceID: task.id, dayKey: DiaryDay.key(day, calendar: calendar),
                      value: task.title, time: task.minute.map(Self.clock))
        } else { return nil }
    }

    public init?(session: FocusSession, calendar: Calendar = .current) {
        guard let end = session.endedAt, !session.isBreak, session.accumulated > 0 else { return nil }
        self.init(kind: .focus, sourceID: session.id, dayKey: DiaryDay.key(end, calendar: calendar),
                  value: session.title, time: Self.clock(end, calendar: calendar), seconds: session.accumulated)
    }

    public init?(plan: BriefPlan) {
        self.init(kind: .intention, sourceID: plan.id, dayKey: plan.dayKey, value: plan.intention)
    }

    public init?(reflection: DailyRecord, next: Bool, calendar: Calendar = .current) {
        self.init(kind: next ? .nextStep : .highlight, sourceID: reflection.id,
                  dayKey: DiaryDay.key(reflection.day, calendar: calendar), value: next ? reflection.next : reflection.win)
    }

    public init?(entry: DiaryEntry) {
        guard let revision = entry.revision else { return nil }
        self.init(kind: .entry, sourceID: entry.id, dayKey: entry.dayKey,
                  value: [entry.title, entry.text].filter { !$0.isEmpty }.joined(separator: "\n"), revision: revision)
    }

    public func matchesCurrent(in db: Database) throws -> Bool {
        let id = link.sourceID
        let now: DiaryMoment?
        switch kind {
        case .completed, .planned: now = try db.get(WorkItem.self, id: id).flatMap { Self(task: $0) }
        case .focus: now = try db.get(FocusSession.self, id: id).flatMap { Self(session: $0) }
        case .highlight, .nextStep: now = try db.get(DailyRecord.self, id: id).flatMap { Self(reflection: $0, next: kind == .nextStep) }
        case .intention: now = try db.get(BriefPlan.self, id: id).flatMap { Self(plan: $0) }
        case .entry: now = try db.get(DiaryEntry.self, id: id).flatMap { Self(entry: $0) }
        }
        return now?.link == link
    }

    /// The same fact-safe representation is available without a model.
    public var statement: String {
        switch kind {
        case .completed: return "Finished “\(text)”\(time.map { " at \($0)" } ?? "")."
        case .planned: return "The plan lists “\(text)”\(time.map { " for \($0)" } ?? "")."
        case .focus: return "I recorded \(duration ?? "time") of focus on “\(text)”."
        case .intention: return "My intention was “\(text)”."
        case .highlight: return "I noted this highlight.\n“\(text)”"
        case .nextStep: return "A next step I wrote down was “\(text)”."
        case .entry: return "I wrote this on \(dayKey).\n“\(text)”"
        }
    }

    public func writingPrompt(for dayKey: String) -> String {
        let firstLine = String(text.split(whereSeparator: \.isNewline).first ?? "")
        let first = firstLine.count <= 84 ? firstLine : String(firstLine.prefix(83)) + "…"
        if self.dayKey < dayKey {
            if kind == .entry {
                return "When I read “\(first)” from \(self.dayKey), what stands out now?"
            }
            return "What has changed since \(self.dayKey), when I recorded “\(first)”?"
        }
        switch kind {
        case .completed: return "What did finishing “\(first)” make possible?"
        case .planned: return "What would be enough progress on “\(first)”?"
        case .focus:
            if text == "Open focus" { return "What held my attention during that focus session?" }
            return "What did I notice while working on “\(first)”?"
        case .intention: return "What is one small way to act on “\(first)”?"
        case .highlight: return "Which detail of “\(first)” do I want to remember?"
        case .nextStep: return "What would make “\(first)” easier to start?"
        case .entry: return "Which part of “\(first)” still matters?"
        }
    }
}
