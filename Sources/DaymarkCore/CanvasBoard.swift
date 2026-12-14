import Foundation

/// Only sticky notes contain authored card text. Every other card follows a
/// typed record by identity. The canvas never stores a title or private body
/// from another module, including in a saved version.
public struct CanvasBoard: Record {
    public static let kind = "canvasBoard"
    public static let maxCards = 96
    public static let maxArrows = 192
    public static let maxVersions = 5
    public static let limit = 12_000
    public static let width = 208
    public static let height = 120
    public static let available: [WorkReference.Kind] = [.task, .note, .project, .question]

    public enum Ink: String, CaseIterable, Codable, Sendable {
        case honey, rose, mint, sky, violet
    }

    public struct Point: Codable, Equatable, Sendable, Hashable {
        public var x: Int
        public var y: Int
        public init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
        public static let origin = Self(0, 0)
        public var valid: Bool { (-limit...limit).contains(x) && (-limit...limit).contains(y) }
        public func shifted(_ dx: Int, _ dy: Int) -> Self {
            func offset(_ coordinate: Int, _ amount: Int) -> Int {
                let safe = min(limit, max(-limit, coordinate))
                return min(limit, max(-limit, safe + min(2 * limit, max(-2 * limit, amount))))
            }
            return Self(offset(x, dx), offset(y, dy))
        }
    }

    public struct Card: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public var position: Point
        public let reference: WorkReference?
        public var text: String
        public var ink: Ink

        public init(sticky text: String, ink: Ink = .honey, at point: Point) {
            id = UUID()
            reference = nil
            position = point
            self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.ink = ink
        }
        public init(reference: WorkReference, at point: Point) {
            id = UUID()
            self.reference = reference
            position = point
            text = ""
            ink = .honey
        }
    }

    public struct Arrow: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public var from: UUID
        public var to: UUID
        public var label: String
        public init(from: UUID, to: UUID, label: String = "") {
            id = UUID()
            self.from = from
            self.to = to
            self.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    public struct Version: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let savedAt: Date
        public let cards: [Card]
        public let arrows: [Arrow]
    }

    public let id: UUID
    public var title: String
    public var cards: [Card]
    public var arrows: [Arrow]
    public private(set) var versions: [Version]
    public private(set) var updatedAt: Date
    // A fresh revision distinguishes concurrent changes even within one second.
    public private(set) var revision: UUID

    public init(title: String, cards: [Card] = [], arrows: [Arrow] = []) {
        id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.cards = cards
        self.arrows = arrows
        versions = []
        updatedAt = Self.instant()
        revision = UUID()
    }

    public var references: Set<WorkReference> {
        var result = Set(cards.compactMap(\.reference))
        for version in versions { result.formUnion(version.cards.compactMap(\.reference)) }
        return result
    }

    public func card(_ id: UUID) -> Card? { cards.first { $0.id == id } }
    public mutating func remove(_ id: UUID) {
        cards.removeAll { $0.id == id }
        arrows.removeAll { $0.from == id || $0.to == id }
    }

    public mutating func move(_ id: UUID, to point: Point) throws {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { throw DaymarkError("This card is missing.") }
        guard point.valid else { throw DaymarkError("Move this card inside the canvas.") }
        cards[index].position = point
    }

    public mutating func remember(_ name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard versions.count < Self.maxVersions else { throw DaymarkError("Remove a saved version to make space for another.") }
        guard Self.singleLine(name, max: 64) else { throw DaymarkError("Name this version in 1 to 64 characters.") }
        versions.insert(Version(id: UUID(), name: name, savedAt: Self.instant(), cards: cards, arrows: arrows), at: 0)
    }

    public mutating func forget(_ id: UUID) {
        versions.removeAll { $0.id == id }
    }

    public mutating func restore(_ id: UUID) throws {
        guard let version = versions.first(where: { $0.id == id }) else { throw DaymarkError("This version is missing.") }
        cards = version.cards
        arrows = version.arrows
    }

    public mutating func renew() {
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updatedAt = Self.instant()
        revision = UUID()
    }

    private static func instant() -> Date { Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970)) }

    private static func singleLine(_ text: String, max: Int, empty: Bool = false) -> Bool {
        text.utf8.count <= max * 12 && text.count <= max && (empty || !text.isEmpty) &&
        text == text.trimmingCharacters(in: .whitespacesAndNewlines) &&
        text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    public func validate() throws {
        guard Self.singleLine(title, max: 100) else { throw DaymarkError("Give this canvas a name of 1 to 100 characters.") }
        try Self.check(cards: cards, arrows: arrows)
        guard versions.count <= Self.maxVersions, Set(versions.map(\.id)).count == versions.count else {
            throw DaymarkError("Check the saved canvas versions.")
        }
        for version in versions {
            guard Self.singleLine(version.name, max: 64) else { throw DaymarkError("Check this version name.") }
            try Self.check(cards: version.cards, arrows: version.arrows)
        }
    }

    private static func check(cards: [Card], arrows: [Arrow]) throws {
        guard cards.count <= maxCards else { throw DaymarkError("A canvas holds up to \(maxCards) cards.") }
        guard arrows.count <= maxArrows else { throw DaymarkError("A canvas holds up to \(maxArrows) arrows.") }
        let ids = Set(cards.map(\.id))
        guard ids.count == cards.count, Set(arrows.map(\.id)).count == arrows.count else {
            throw DaymarkError("Cards and arrows must have distinct identities.")
        }
        var links = Set<WorkReference>()
        for card in cards {
            guard card.position.valid else { throw DaymarkError("Move this card inside the canvas.") }
            if let reference = card.reference {
                guard available.contains(reference.kind), card.text.isEmpty else {
                    throw DaymarkError("Choose a task, note, project or research question.")
                }
                guard links.insert(reference).inserted else { throw DaymarkError("This item is already on the canvas.") }
            } else {
                guard !card.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      card.text.utf8.count <= 4096, card.text.count <= 640, !card.text.contains("\0") else {
                    throw DaymarkError("Keep this sticky note between 1 and 640 characters.")
                }
            }
        }
        var pairs = Set<Set<UUID>>()
        for arrow in arrows {
            guard ids.contains(arrow.from), ids.contains(arrow.to), arrow.from != arrow.to else {
                throw DaymarkError("Choose two different cards on this canvas.")
            }
            guard pairs.insert([arrow.from, arrow.to]).inserted else {
                throw DaymarkError("These cards already share an arrow. Edit that connection to change it.")
            }
            guard Self.singleLine(arrow.label, max: 40, empty: true) else {
                throw DaymarkError("Use up to 40 characters on one line for the arrow label.")
            }
        }
    }
}

/// A canvas write compares every reviewed field in the same transaction
/// as link verification. Missing historical targets remain recoverable
/// placeholders. A newly linked record must exist at the time of the write.
public struct CanvasService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    @discardableResult
    public func save(_ proposal: CanvasBoard, replacing previous: CanvasBoard?) throws -> CanvasBoard {
        var board = proposal
        board.renew()
        try replace(previous, with: board)
        return board
    }

    public struct Receipt: Sendable {
        public let before: CanvasBoard?
        public let after: CanvasBoard?
    }

    public func commit(_ board: CanvasBoard?, replacing previous: CanvasBoard?) throws -> Receipt {
        if let board {
            let saved = try save(board, replacing: previous)
            return Receipt(before: previous, after: saved)
        }
        try replace(previous, with: nil)
        return Receipt(before: previous, after: nil)
    }

    /// An undo can reinstate a missing link, but cannot create a source
    /// in its place. Use a fresh revision even when the contents match.
    public func undo(_ receipt: Receipt) throws {
        var before = receipt.before
        before?.renew()
        try replace(receipt.after, with: before, undo: true)
    }

    private func replace(_ previous: CanvasBoard?, with board: CanvasBoard?, undo: Bool = false) throws {
        guard let id = previous?.id ?? board?.id,
              board == nil || board?.id == id else { throw DaymarkError("Choose the original canvas.") }
        try board?.validate()
        try database.transaction {
            guard try database.get(CanvasBoard.self, id: id) == previous else {
                throw DaymarkError("This canvas changed. Check its current cards and try again.")
            }
            guard let board else {
                try database.delete(CanvasBoard.self, id: id)
                return
            }
            let added = board.references.subtracting(previous?.references ?? [])
            for link in added where !undo {
                let found: Bool
                switch link.kind {
                case .task: found = try database.get(WorkItem.self, id: link.id) != nil
                case .note: found = try database.get(Note.self, id: link.id) != nil
                case .project: found = try database.get(Project.self, id: link.id) != nil
                case .question: found = try database.get(ResearchQuestion.self, id: link.id) != nil
                default: found = false
                }
                guard found else { throw DaymarkError("A linked item is missing. Check the source before adding it.") }
            }
            try database.save(board)
        }
    }
}
