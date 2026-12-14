import Foundation

extension Reschedule {
    public static func preview(_ options: Options, in db: Database, planner: Planner = Planner(),
                               now: Date? = nil) throws -> Self {
        let snapshot = try db.transaction { try Snapshot(in: db) }
        return try snapshot.proposal(options, busy: [], planner: planner, now: now ?? Date())
    }

    /// Re-evaluate the day under the database write lock. The caller must also
    /// reject a loading, missing or incomplete desktop calendar projection.
    @discardableResult
    public static func apply(_ options: Options, digest: String, in db: Database, calendarBlocks: [WorkItem] = [],
                             planner: Planner = Planner(), now: Date? = nil) throws -> Receipt {
        try db.transaction {
            let snapshot = try Snapshot(in: db)
            let proposal = try snapshot.proposal(options, busy: calendarBlocks, planner: planner, now: now ?? Date())
            guard proposal.digest == digest else {
                throw DaymarkError("Times or tasks changed after review. Refresh the preview before moving anything.")
            }
            let changes = proposal.changes
            guard !changes.isEmpty else { throw DaymarkError("No selected tasks can move in this window.") }
            let protection = Protection(changes: changes, options: proposal.options, snapshot: snapshot,
                                        busy: calendarBlocks, planner: planner)
            let latest = now ?? Date()
            guard changes.allSatisfy({ change in
                guard let day = change.after.day, let minute = change.after.minute,
                      let start = planner.date(on: day, minute: minute) else { return false }
                return start >= latest
            }) else { throw DaymarkError("A proposed start time has passed. Refresh the preview.") }
            try planner.apply(changes, to: db)
            return Receipt(proposal: proposal, original: protection)
        }
    }

    public struct Receipt: Sendable {
        public let proposal: Reschedule
        fileprivate let original: Protection

        /// Restore the original overlaps only. Another task, event, linked
        /// delivery or active timer added since the move must not be displaced.
        public func undo(in db: Database, calendarBlocks: [WorkItem] = [], planner: Planner = Planner()) throws {
            try db.transaction {
                let fresh = try Snapshot(in: db)
                let changes = proposal.changes
                let current = Protection(changes: changes, options: proposal.options, snapshot: fresh,
                                         busy: calendarBlocks, planner: planner)
                guard current == original else {
                    throw DaymarkError("The original schedule or linked work changed. Review the blocks in Planner.")
                }
                try planner.apply(changes.map(\.reversed), to: db, allowConflicts: true)
            }
        }
    }

    fileprivate struct Snapshot {
        let tasks: [WorkItem]
        let projects: [Project]
        let sessions: [FocusSession]
        let hours: WorkHours?
        let returnWindows: [ReturnWindow]

        init(in db: Database) throws {
            tasks = try db.all(WorkItem.self)
            projects = try db.all(Project.self)
            sessions = try db.all(FocusSession.self).filter(\.active)
            hours = try WorkHours.active(in: db)
            returnWindows = try db.all(ReturnWindow.self)
        }

        func proposal(_ options: Options, busy: [WorkItem], planner: Planner, now: Date) throws -> Reschedule {
            try Reschedule.preview(options, tasks: tasks, projects: projects, sessions: sessions, workHours: hours,
                                   calendarBlocks: busy, planner: planner, now: now, returnWindows: returnWindows)
        }
    }

    /// This value lives only inside the Undo closure. It contains neither
    /// calendar titles nor task text. Planner compares each moved task itself.
    fileprivate struct Protection: Equatable, Sendable {
        struct Neighbor: Equatable, Sendable {
            let id: UUID
            let day: Date?
            let minute: Int?
            let duration: Int
            let done: Bool
            let waitsFor: [UUID]

            init(_ item: WorkItem) {
                id = item.id
                day = item.day
                minute = item.minute
                duration = item.duration
                done = item.isDone
                waitsFor = item.waitsFor
            }
        }

        let zone: String
        let workHours: WorkHours?
        let archived: Set<UUID>
        let active: Set<UUID>
        let reserved: Set<UUID>
        let neighbors: [UUID: Neighbor]

        init(changes: [PlannerChange], options: Options, snapshot: Snapshot, busy: [WorkItem], planner: Planner) {
            zone = planner.calendar.timeZone.identifier
            workHours = snapshot.hours
            let moved = Set(changes.map(\.id))
            let projects = Set(changes.compactMap { $0.before.projectID })
            archived = projects.intersection(snapshot.projects.lazy.filter(\.archived).map(\.id))
            active = moved.intersection(snapshot.sessions.compactMap(\.taskID))
            reserved = moved.intersection(snapshot.returnWindows.flatMap(\.taskIDs))
            let inputs = Set(changes.flatMap { $0.before.waitsFor })
            let intervals = changes.map { change -> Range<Int> in
                let first = change.before.minute ?? 0
                return (first - options.gap)..<(first + change.before.duration + options.gap)
            }
            var related: [UUID: Neighbor] = [:]
            for task in snapshot.tasks where !moved.contains(task.id) {
                if inputs.contains(task.id) || task.waitsFor.contains(where: moved.contains) {
                    related[task.id] = Neighbor(task)
                }
            }
            // Include the preceding day and two days ahead for an overnight
            // block followed by the maximum one-day gap.
            let days = planner.days(starting: planner.addingDays(-1, to: options.day), count: 4,
                                    tasks: snapshot.tasks + busy)
            for (index, day) in days.enumerated() {
                let offset = 1440 * (index - 1)
                for block in day.blocks where !moved.contains(block.id) {
                    let range = (block.start + offset)..<(block.end + offset)
                    if intervals.contains(where: { $0.overlaps(range) }) { related[block.id] = Neighbor(block.item) }
                }
            }
            neighbors = related
        }
    }
}
