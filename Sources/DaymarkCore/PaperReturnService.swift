import Foundation

private struct PaperSwitches: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// Export checks run when choosing rows, registering a page, showing its
/// preview and handing it to the Mac. A page is never permission to read
/// records which later became private.
public struct PaperReturnPolicy: Sendable {
    public let disabled: Set<String>
    public let exclusions: Set<MemorySourceKey>

    public init(disabled: Set<String>, exclusions: Set<MemorySourceKey>) {
        self.disabled = disabled
        self.exclusions = exclusions
    }

    static func read(_ db: Database, needTasks: Bool = true) throws -> Self {
        let disabled = try db.all(PaperSwitches.self, limit: 1).first?.disabled ?? []
        guard !disabled.contains("paperReturn"), !needTasks || !disabled.contains("tasks") else {
            throw DaymarkError("Turn on Paper return and Tasks to use a checklist.")
        }
        return Self(disabled: disabled, exclusions: try MemoryPolicy.current(db).exclusions)
    }

    public func permits(_ task: WorkItem) -> Bool {
        if let project = task.projectID,
           disabled.contains("projects") || exclusions.contains(.init(kind: Project.kind, id: project)) { return false }
        return !disabled.contains("tasks") && !disabled.contains("paperReturn") &&
            !exclusions.contains(.init(task)) && MemoryScreen.allowed(task.tags) && MemoryScreen.allowed(task.title)
    }

    func readable(_ task: WorkItem, in database: Database) throws -> Bool {
        guard permits(task) else { return false }
        if let project = task.projectID {
            return try database.get(Project.self, id: project)?.archived == false
        }
        return true
    }

    /// A paper row maps to one original task even if the priority list,
    /// planned day and deadline refer to it three times.
    public func candidates(tasks: [WorkItem], projects: [Project], briefs: [BriefPlan],
                           day: Date, all: Bool = false, calendar: Calendar = .current) -> [WorkItem] {
        let active = Set(projects.filter { !$0.archived }.map(\.id))
        let eligible = tasks.filter {
            !$0.isDone && ($0.projectID.map(active.contains) ?? true) && permits($0)
        }
        let plan = PaperPlan(first: day, count: 1, tasks: eligible,
                             plans: disabled.contains("briefing") ? [] : briefs, calendar: calendar)
        guard let first = plan.days.first else { return [] }
        let byID = Dictionary(eligible.map { ($0.id, $0) }, uniquingKeysWith: { saved, _ in saved })
        var seen = Set<UUID>()
        var result = (first.priorities + first.agenda).compactMap { item -> WorkItem? in
            seen.insert(item.id).inserted ? byID[item.id] : nil
        }
        if all {
            result += eligible.filter { seen.insert($0.id).inserted }.sorted(by: WorkItem.plannedOrder)
        }
        return result
    }
}

public struct PaperReturnService: Sendable {
    public let database: Database
    public let calendar: Calendar
    var unavailable: DaymarkError { DaymarkError("The page or a selected task changed. Review the latest version and try again.") }

    public init(database: Database, calendar: Calendar = .current) {
        self.database = database
        self.calendar = calendar
    }

    static func printedTitle(_ title: String) -> String {
        String(title.prefix(500)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func sequence<T: Record>(_ type: T.Type, _ id: UUID) throws -> Int64 {
        guard let sequence = try database.proposalSequence(type, id: id) else { throw unavailable }
        return sequence
    }

    /// A proof has no side effects. Only the later explicit Keep action
    /// makes its opaque code usable with the workspace.
    public func proof(day: Date, stock: PaperChecklist.Stock, tasks: [WorkItem],
                      now: Date = Date()) throws -> PaperReturnProof {
        guard (1...PaperReturnLayout.capacity).contains(tasks.count), Set(tasks.map(\.id)).count == tasks.count else {
            throw DaymarkError("Choose one to twelve different open tasks for this sheet.")
        }
        return try database.memoryRead {
            let policy = try PaperReturnPolicy.read(database)
            let triage = Triage(database: database, calendar: calendar)
            var slots = [PaperChecklist.Slot]()
            var titles = [String]()
            for snapshot in tasks {
                let task = try triage.checked(snapshot)
                let title = Self.printedTitle(task.title)
                guard !task.isDone, !title.isEmpty, try policy.readable(task, in: database) else { throw unavailable }
                slots.append(.init(id: task.id, sequence: try sequence(WorkItem.self, task.id)))
                titles.append(title)
            }
            let sheet = PaperChecklist(day: calendar.startOfDay(for: day), stock: stock,
                                       issued: Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)), slots: slots)
            return PaperReturnProof(page: sheet, titles: titles)
        }
    }

    @discardableResult
    public func keep(_ proof: PaperReturnProof) throws -> PaperReturnReview {
        try database.transaction {
            let page = proof.page
            try page.validate()
            guard try database.get(PaperChecklist.self, id: page.id) == nil, !page.closed, page.batches.isEmpty else {
                throw unavailable
            }
            try database.save(page)
            let review = try current(page.id)
            guard review.printable == proof else { throw unavailable }
            return review
        }
    }

    public func review(_ id: UUID) throws -> PaperReturnReview {
        try database.memoryRead { try current(id) }
    }

    public func recheck(_ proof: PaperReturnProof) throws {
        guard try review(proof.page.id).printable == proof else { throw unavailable }
    }

    func current(_ id: UUID) throws -> PaperReturnReview {
        let policy = try PaperReturnPolicy.read(database)
        guard let page = try database.get(PaperChecklist.self, id: id) else {
            throw DaymarkError("This checklist is no longer in this workspace.")
        }
        try page.validate()
        let applied = page.confirmed
        let rows = try page.slots.enumerated().map { index, slot -> PaperReturnReview.Row in
            guard let task = try database.get(WorkItem.self, id: slot.id), try policy.readable(task, in: database) else {
                return .init(id: slot.id, index: index, status: .unavailable, task: nil)
            }
            let status: PaperReturnReview.Status
            if applied.contains(slot.id) { status = .confirmed }
            else if task.isDone { status = .complete }
            else if try sequence(WorkItem.self, slot.id) != slot.sequence { status = .changed }
            else { status = .ready }
            return .init(id: slot.id, index: index, status: status, task: task)
        }
        return .init(page: page, rows: rows, version: try sequence(PaperChecklist.self, id))
    }

    private func checked(_ review: PaperReturnReview) throws -> PaperChecklist {
        _ = try PaperReturnPolicy.read(database)
        guard try sequence(PaperChecklist.self, review.page.id) == review.version,
              try database.get(PaperChecklist.self, id: review.page.id) == review.page else { throw unavailable }
        return review.page
    }

    public func setClosed(_ value: Bool, on review: PaperReturnReview) throws {
        try database.transaction {
            var page = try checked(review)
            page.closed = value
            page.revision = UUID()
            try database.save(page)
        }
    }

    public func remove(_ review: PaperReturnReview) throws {
        try database.transaction {
            let page = try checked(review)
            try database.delete(PaperChecklist.self, id: page.id)
        }
    }

    public func setSharing(_ enabled: Bool, replacing previous: PaperReturnAccess?) throws {
        try database.transaction {
            _ = try PaperReturnPolicy.read(database, needTasks: enabled)
            guard try database.get(PaperReturnAccess.self, id: PaperReturnAccess.key) == previous else { throw unavailable }
            try database.save(PaperReturnAccess(shareTotals: enabled))
        }
    }

    public func sharedTotals() throws -> PaperReturnTotals {
        try database.memoryRead {
            _ = try PaperReturnPolicy.read(database)
            guard try database.get(PaperReturnAccess.self, id: PaperReturnAccess.key)?.shareTotals == true else {
                throw DaymarkError("Sharing is off. Review totals in Paper return on this Mac.")
            }
            return PaperReturnTotals(try database.all(PaperChecklist.self))
        }
    }
}
