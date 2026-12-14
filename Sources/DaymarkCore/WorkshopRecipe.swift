import Foundation

/// A finite sequence of local operations. No expressions, commands or executable data.
public struct WorkshopRecipe: Record {
    public static let kind = "workshopRecipe"
    public static let batchLimit = 25
    public static let routeLimit = 6

    public enum Extraction: String, Codable, CaseIterable, Sendable {
        case actions, meeting, checkboxes, marked, list
    }

    public struct Destination: Equatable, Codable, Sendable {
        public var projectID: UUID?
        public var minutes: Int
        public var priority: Int

        public init(projectID: UUID? = nil, minutes: Int = 30, priority: Int = 0) {
            self.projectID = projectID
            self.minutes = minutes
            self.priority = priority
        }
    }

    public struct Branch: Identifiable, Equatable, Codable, Sendable {
        public let id: UUID
        public var tag: String
        public var destination: Destination

        public init(tag: String = "", destination: Destination = .init()) {
            self.id = UUID()
            self.tag = tag
            self.destination = destination
        }
    }

    public let id: UUID
    public var name: String
    /// Automatic selection takes the most recently saved matches, up to batchLimit.
    /// Manual selection retains identifiers only, never excerpts or note titles.
    public var automatic = true
    public var noteIDs: [UUID] = []
    public var sourceProjectID: UUID?
    public var tag = ""
    public var extraction: Extraction
    public var marker = "TODO:"
    public var branches: [Branch] = []
    public var includeUnmatched = true
    public var fallback = Destination()
    public var copyTags = false

    public init(name: String, extraction: Extraction = .actions) {
        self.id = UUID()
        self.name = name
        self.extraction = extraction
    }

    public var requiresProjects: Bool {
        sourceProjectID != nil || (includeUnmatched && fallback.projectID != nil) || branches.contains { $0.destination.projectID != nil }
    }

    public func validate() throws {
        guard WorkshopText.valid(name, bytes: 320) else {
            throw DaymarkError("Name this recipe on one line, using up to 320 bytes.")
        }
        guard noteIDs.count <= Self.batchLimit, Set(noteIDs).count == noteIDs.count else {
            throw DaymarkError("Pick up to \(Self.batchLimit) different notes.")
        }
        guard WorkshopText.valid(marker, bytes: 80) else {
            throw DaymarkError("Use a short, visible line marker such as TODO:")
        }
        guard tag.isEmpty || WorkshopText.valid(WorkshopText.tag(tag), bytes: 128) else {
            throw DaymarkError("Enter one note tag or clear the filter.")
        }
        guard branches.count <= Self.routeLimit, includeUnmatched || !branches.isEmpty,
              Set(branches.map(\.id)).count == branches.count else {
            throw DaymarkError("Use up to \(Self.routeLimit) routes and keep at least one destination.")
        }
        var tags = Set<String>()
        for branch in branches {
            let tag = WorkshopText.tag(branch.tag)
            guard WorkshopText.valid(tag, bytes: 128), tags.insert(tag).inserted else {
                throw DaymarkError("Give each route a different note tag.")
            }
            try branch.destination.validate()
        }
        if includeUnmatched { try fallback.validate() }
    }
}

extension WorkshopRecipe.Destination {
    func validate() throws {
        guard (1...1440).contains(minutes), (0...3).contains(priority) else {
            throw DaymarkError("Each task needs 1 to 1,440 minutes and priority 0 to 3.")
        }
    }
}

enum WorkshopText {
    static func valid(_ text: String, bytes: Int) -> Bool {
        text.utf8.count <= bytes && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !text.contains("\0") && !text.contains(where: \.isNewline)
    }

    static func key(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }

    static func tag(_ raw: String) -> String {
        let normalized = key(raw)
        return normalized.hasPrefix("#") ? String(normalized.dropFirst()).trimmingCharacters(in: .whitespaces) : normalized
    }
}
