import Foundation
import CryptoKit

/// A prepared, re-encoded PNG. It lives in a separate SQLite record so
/// refreshing a widget never loads image bytes. Never exposed to MCP.
public struct ProofImage: Record {
    public static let kind = "proofImage"
    public static let byteLimit = 16 * 1024 * 1024
    public let id: UUID
    public let png: Data
    public init(png: Data) { self.id = UUID(); self.png = png }
    public var fingerprint: String { SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() }
}

public struct VisualProof: Record {
    public static let kind = "visualProof"
    public enum Appearance: String, CaseIterable, Codable, Sendable {
        case light, dark, original
        public var title: String { self == .original ? "Unspecified" : rawValue.capitalized }
    }
    public enum Verdict: String, CaseIterable, Codable, Sendable {
        case accepted, unresolved
        public var title: String { self == .accepted ? "Accepted" : "Still open" }
    }
    public enum State: String, CaseIterable, Sendable {
        case open, check, accepted
        public var title: String {
            switch self {
            case .open: return "Open"
            case .check: return "Verify"
            case .accepted: return "Accepted"
            }
        }
    }
    public struct Version: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let hash: String
        public let width: Int
        public let height: Int
        public let scale: Int
        public let bytes: Int
        public let addedAt: Date
        public init(name: String, image: ProofImage, width: Int, height: Int, scale: Int, now: Date = Date()) {
            self.id = image.id
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.hash = image.fingerprint
            self.width = width
            self.height = height
            self.scale = scale
            self.bytes = image.png.count
            addedAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        }
        public var valid: Bool {
            (1...3).contains(scale) && (1...8192).contains(width) && (1...8192).contains(height)
                && width * height <= 25_000_000 && (1...ProofImage.byteLimit).contains(bytes)
                && hash.count == 64 && VisualProof.label(name, limit: 72)
        }
        public func aligned(with other: Self) -> Bool {
            valid && other.valid && width * other.scale == other.width * scale && height * other.scale == other.height * scale
        }
    }
    public struct Review: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let version: UUID
        public let verdict: Verdict
        public let note: String
        public let reviewedAt: Date
        public init(version: UUID, verdict: Verdict, note: String, now: Date = Date()) {
            self.id = UUID()
            self.version = version
            self.verdict = verdict
            self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            reviewedAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        }
    }
    public struct Adjustment: Codable, Equatable, Sendable {
        public let version: UUID
        public let region: ProofRegion
        public let priorReviews: Int
    }
    public struct Issue: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let version: UUID
        public let region: ProofRegion
        public let title: String
        public let expected: String
        public fileprivate(set) var taskID: UUID?
        public fileprivate(set) var history: [Review]
        public fileprivate(set) var adjustments: [Adjustment] = []

        public init(title: String, expected: String, version: UUID, region: ProofRegion, taskID: UUID? = nil) {
            id = UUID()
            self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            self.expected = expected.trimmingCharacters(in: .whitespacesAndNewlines)
            self.version = version
            self.region = region
            self.taskID = taskID
            self.history = []
        }
        public func state(at selected: Version) -> State {
            let skip = adjustments.last { $0.version == selected.id }?.priorReviews ?? 0
            if let review = history.dropFirst(max(0, skip)).last(where: { $0.version == selected.id }) {
                return review.verdict == .accepted ? .accepted : .open
            }
            return selected.id == version ? .open : .check
        }
    }

    public let id: UUID
    public let title: String
    public let locale: String
    public let appearance: Appearance
    public let original: Version
    public private(set) var revisions: [Version]
    public private(set) var issues: [Issue]
    public var current: Version { revisions.last ?? original }
    public var versions: [Version] { [original] + revisions }
    public var storage: Int { versions.reduce(0) { $0 + $1.bytes } }

    public init(title: String, locale: String = "", appearance: Appearance = .original, original: Version) {
        self.id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.locale = locale.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appearance = appearance
        self.original = original
        revisions = []
        issues = []
    }

    public func count(_ state: State) -> Int { issues.filter { $0.state(at: current) == state }.count }
    public func region(for issue: Issue, on version: Version) -> ProofRegion? {
        let list = versions
        guard let target = list.firstIndex(of: version),
              let first = list.firstIndex(where: { $0.id == issue.version }), target >= first else { return nil }
        let lastMove = issue.adjustments.last { move in list[first...target].contains { $0.id == move.version } }
        guard let source = list.first(where: { $0.id == (lastMove?.version ?? issue.version) }),
              version.aligned(with: source) else { return nil }
        return (lastMove?.region ?? issue.region).scaled(from: source.scale, to: version.scale)
    }

    public func revising(_ new: Version, locale: String, appearance: Appearance) throws -> Self {
        guard self.locale.localizedCaseInsensitiveCompare(locale.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame,
              appearance == self.appearance else {
            throw DaymarkError("Use the same language and appearance, or start another proof.")
        }
        guard new.aligned(with: original) else {
            throw DaymarkError("The logical dimensions differ. Check the scale or start a new proof for this size.")
        }
        guard new.hash != current.hash else { throw DaymarkError("This image matches the current revision.") }
        var value = self
        value.revisions.append(new)
        try value.validate()
        return value
    }

    public func adding(_ issue: Issue) throws -> Self {
        guard issue.version == current.id else { throw DaymarkError("Mark the current revision.") }
        var value = self
        value.issues.append(issue)
        try value.validate()
        return value
    }

    public func reviewing(_ issue: UUID, verdict: Verdict, note: String, now: Date = Date()) throws -> Self {
        guard let index = issues.firstIndex(where: { $0.id == issue }) else { throw DaymarkError("That issue is no longer available.") }
        var value = self
        value.issues[index].history.append(Review(version: current.id, verdict: verdict, note: note, now: now))
        try value.validate()
        return value
    }

    public func moving(_ issue: UUID, to new: ProofRegion) throws -> Self {
        guard let index = issues.firstIndex(where: { $0.id == issue }) else { throw DaymarkError("The issue was removed.") }
        guard issues[index].version != current.id else { throw DaymarkError("Move a pin on a later revision.") }
        var value = self
        let change = Adjustment(version: current.id, region: new, priorReviews: issues[index].history.count)
        value.issues[index].adjustments.append(change)
        try value.validate()
        return value
    }

    public func linking(_ issue: UUID, to taskID: UUID?) throws -> Self {
        guard let index = issues.firstIndex(where: { $0.id == issue }) else { throw DaymarkError("The issue was removed.") }
        var value = self
        value.issues[index].taskID = taskID
        try value.validate()
        return value
    }
    public func removing(_ issue: UUID) -> Self {
        var value = self
        value.issues.removeAll { $0.id == issue }
        return value
    }

    private static func label(_ text: String, limit: Int) -> Bool {
        !text.isEmpty && text.count <= limit && text.utf8.count <= limit * 12 &&
            !text.contains(where: { $0.isNewline }) && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public func validate() throws {
        guard Self.label(title, limit: 140), locale.isEmpty || Self.label(locale, limit: 36) else {
            throw DaymarkError("Give the proof a short title and a language label of at most 36 characters.")
        }
        let list = versions
        guard original.valid, list.count <= 50, list.allSatisfy({ $0.aligned(with: original) }),
              Set(list.map(\.id)).count == list.count, storage <= 128 * 1024 * 1024 else {
            throw DaymarkError("Check the image size and alignment. A proof can hold 50 versions or 128 MB.")
        }
        guard issues.count <= 250, Set(issues.map(\.id)).count == issues.count else {
            throw DaymarkError("Keep at most 250 separate issues in each proof.")
        }
        for issue in issues {
            guard let index = list.firstIndex(where: { $0.id == issue.version }),
                  issue.region.fits(width: list[index].width, height: list[index].height),
                  Self.label(issue.title, limit: 160), issue.expected.count <= 1500, issue.expected.utf8.count <= 18000 else {
                throw DaymarkError("Choose a region within the image, a short title and up to 1,500 characters of guidance.")
            }
            guard issue.adjustments.count <= 150, issue.adjustments.allSatisfy({ adjustment in
                guard let revision = list.firstIndex(where: { $0.id == adjustment.version }), revision > index else { return false }
                return (0...issue.history.count).contains(adjustment.priorReviews) &&
                    adjustment.region.fits(width: list[revision].width, height: list[revision].height)
            }) else { throw DaymarkError("Position this pin within the later revision. Each pin allows 150 moves.") }
            guard issue.history.count <= 150, Set(issue.history.map(\.id)).count == issue.history.count,
                  issue.history.allSatisfy({ review in
                    review.note.count <= 600 && review.note.utf8.count <= 7200 && list[index...].contains { $0.id == review.version }
                  }) else { throw DaymarkError("Check the review history and keep each review under 601 characters.") }
        }
    }
}
