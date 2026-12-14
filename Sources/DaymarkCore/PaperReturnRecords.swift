import Foundation

/// The only persisted page data. These are references and optimistic
/// versions, never task titles, scans, file bookmarks or extracted text.
public struct PaperChecklist: Record {
    public static let kind = "paperChecklist"
    public enum Stock: String, Codable, Sendable, CaseIterable {
        case a4 = "A4", letter = "US Letter"
        public var points: CGSize {
            self == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792)
        }
    }
    public struct Slot: Codable, Sendable, Equatable, Identifiable {
        public let id: UUID
        public internal(set) var sequence: Int64
    }
    public struct Batch: Codable, Sendable, Equatable, Identifiable {
        public struct Change: Codable, Sendable, Equatable, Identifiable {
            public let id: UUID
            let written: Int64
            let spawned: Int64?
            public var createdRepeat: Bool { spawned != nil }
        }
        public let id: UUID
        public let submitted: Date
        public let completed: Date
        public let changes: [Change]
        public internal(set) var undone: Date?
        public var repeats: Int { changes.filter(\.createdRepeat).count }
    }

    public let id: UUID
    public let format: Int
    public internal(set) var revision: UUID
    public let stock: Stock
    @RequiredCivilDay public private(set) var day: Date
    public let issued: Date
    public internal(set) var slots: [Slot]
    public internal(set) var batches = [Batch]()
    public internal(set) var closed = false

    init(day: Date, stock: Stock, issued: Date, slots: [Slot]) {
        id = UUID()
        format = PaperReturnLayout.format
        revision = UUID()
        self.day = day
        self.stock = stock
        self.issued = issued
        self.slots = slots
    }

    public var layout: PaperReturnLayout { PaperReturnLayout(token: id, count: slots.count) }
    public var label: String { String(id.uuidString.prefix(8)) }
    public var confirmed: Set<UUID> {
        Set(batches.filter { $0.undone == nil }.flatMap { $0.changes.map(\.id) })
    }
    public var waiting: Bool { !closed && confirmed.count < slots.count }
    public var lastChange: Date { batches.map { $0.undone ?? $0.submitted }.max() ?? issued }

    func validate() throws {
        guard format == PaperReturnLayout.format, (1...PaperReturnLayout.capacity).contains(slots.count),
              Set(slots.map(\.id)).count == slots.count, slots.allSatisfy({ $0.sequence > 0 }),
              Set(batches.map(\.id)).count == batches.count, batches.count <= 500 else {
            throw DaymarkError("This checklist has an unsupported layout or history.")
        }
        let references = Set(slots.map(\.id))
        var active = Set<UUID>()
        for batch in batches {
            let ids = Set(batch.changes.map(\.id))
            guard !ids.isEmpty, ids.count == batch.changes.count, ids.isSubset(of: references),
                  batch.undone != nil || ids.isDisjoint(with: active) else {
                throw DaymarkError("Couldn’t verify this page’s completion history.")
            }
            if batch.undone == nil { active.formUnion(ids) }
        }
    }
}

public struct PaperReturnProof: Sendable, Equatable {
    public let page: PaperChecklist
    public let titles: [String]
}

public struct PaperReturnReview: Sendable, Equatable {
    public enum Status: String, Sendable {
        case ready = "Open"
        case confirmed = "Confirmed"
        case complete = "Already done"
        case changed = "Edited since printing"
        case unavailable = "Unavailable"
    }
    public struct Row: Sendable, Identifiable, Equatable {
        public let id: UUID
        public let index: Int
        public let status: Status
        public let task: WorkItem?
        public var title: String { task?.title ?? "Task unavailable" }
    }
    public let page: PaperChecklist
    public let rows: [Row]
    let version: Int64

    public func validate(_ scan: PaperScan) throws {
        guard scan.layout == page.layout, scan.boxes.count == rows.count else {
            throw DaymarkError("This scan belongs to a different checklist. Match the eight characters printed at the bottom.")
        }
        guard page.waiting else { throw DaymarkError("This checklist is already closed or fully confirmed.") }
    }

    /// The PDF is only available while every printed reference is current.
    public var printable: PaperReturnProof? {
        guard page.waiting, rows.allSatisfy({ $0.status == .ready }) else { return nil }
        return PaperReturnProof(page: page, titles: rows.map { PaperReturnService.printedTitle($0.title) })
    }
}

public struct PaperReturnPlan: Sendable {
    public struct Action: Sendable, Identifiable {
        public let row: PaperReturnReview.Row
        public let next: RecurrenceForecast?
        public let mark: PaperScan.Mark
        public var id: UUID { row.id }
    }
    public let page: PaperChecklist
    public let actions: [Action]
    public let completed: Date
    let version: Int64
    let timeZone: TimeZone
}

public struct PaperReturnAccess: Record {
    public static let kind = "paperReturnAccess"
    static let key = UUID(uuidString: "029A4EC8-23EB-465A-B8B1-267245CC932E")!
    public let id: UUID
    public let revision: UUID
    public let shareTotals: Bool
    init(shareTotals: Bool) {
        id = Self.key
        revision = UUID()
        self.shareTotals = shareTotals
    }
}

/// The external read surface has no page token, title, task identifier or timestamp.
public struct PaperReturnTotals: Codable, Sendable, Equatable {
    public let waitingPages: Int
    public let confirmedTasks: Int

    public init(_ pages: [PaperChecklist]) {
        waitingPages = pages.filter(\.waiting).count
        confirmedTasks = pages.reduce(0) { $0 + $1.confirmed.count }
    }
}
