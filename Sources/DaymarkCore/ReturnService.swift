import Foundation

private struct ReturnPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// Each reviewed pair, including two brand-new tasks, commits in one write.
/// Calendar availability and private task snapshots live only in the app's
/// short-lived review and undo values.
public struct ReturnService: Sendable {
    let db: Database
    let planner: Planner

    public init(_ database: Database, planner: Planner = Planner()) {
        db = database
        self.planner = planner
    }

    public struct Counts: Sendable, Codable, Equatable {
        public let windows: Int
        public let readyMarks: Int
        public let overnight: Int
    }

    public func sharedCounts() throws -> Counts {
        try db.memoryRead {
            try access()
            let links = try db.all(ReturnWindow.self).filter(\.shareCounts)
            return Counts(windows: links.count, readyMarks: links.filter { $0.actualReady != nil }.count,
                          overnight: links.filter { row in
                              var calendar = Calendar(identifier: .gregorian)
                              if let zone = TimeZone(identifier: row.zone) { calendar.timeZone = zone }
                              return !calendar.isDate(row.launch.start, inSameDayAs: row.check.start)
                          }.count)
        }
    }

    fileprivate struct Stamp: Equatable, Sendable {
        let zone: String
        let sources: [String: MemoryStamp]
        let tasks: [UUID: Int64]
    }

    /// Planner starts, prerequisite ends and the elapsed portion of today's
    /// capacity change at civil minute boundaries. A reviewed pair may be
    /// reused on this connection until then. Exact starts, versions, calendar
    /// input and permissions are checked separately at write time.
    fileprivate struct Checkpoint: Equatable, Sendable {
        let database: Database
        let instant: Date
        let calendar: Calendar

        static func == (a: Checkpoint, b: Checkpoint) -> Bool {
            a.database === b.database && a.instant == b.instant && a.calendar == b.calendar
        }

        func current(in db: Database, at date: Date, planner: Planner) -> Bool {
            database === db && calendar == planner.calendar && date >= instant &&
                date.timeIntervalSince(instant) < 60 && calendar.isDate(instant, equalTo: date, toGranularity: .minute)
        }
    }

    public struct Review: Equatable, Sendable {
        public let request: ReturnRequest
        public let pair: ReturnPair
        public let launchOrigin: ReturnWindow.Visit.Origin
        public let checkOrigin: ReturnWindow.Visit.Origin
        public let inProgress: Bool
        fileprivate let stamp: Stamp
        fileprivate let context: PlannerAvailability
        fileprivate let acceptLate: Bool
        fileprivate let checkpoint: Checkpoint
    }

    public struct Receipt: Sendable {
        public let saved: ReturnWindow?
        public let previous: ReturnWindow?
        fileprivate let originals: [WorkItem]
        fileprivate let created: Set<UUID>
        fileprivate let previousTasks: [UUID: Int64]
        fileprivate let final: Stamp
        fileprivate let context: PlannerAvailability?
        fileprivate let written: Int64?
    }

    private var stale: DaymarkError { DaymarkError("The tasks, times or return window changed. Review this pair again.") }

    private func access() throws {
        let disabled = try db.all(ReturnPreferences.self, limit: 1).first?.disabled ?? []
        guard disabled.isDisjoint(with: ["returnWindows", "tasks", "planner"]) else {
            throw DaymarkError("Enable Return windows, Tasks and Planner in Settings.")
        }
    }

    private func stamp(_ ids: [UUID]) throws -> Stamp {
        var result = [UUID: Int64]()
        for id in ids { result[id] = try db.proposalSequence(WorkItem.self, id: id) }
        let kinds = [WorkItem.kind, Project.kind, FocusSession.kind, WorkHours.kind, ReturnWindow.kind, DispatchPlan.kind]
        return .init(zone: planner.calendar.timeZone.identifier, sources: try db.memoryCounts(kinds), tasks: result)
    }

    private func current(_ window: ReturnWindow) throws {
        try access()
        guard try db.get(ReturnWindow.self, id: window.id) == window else { throw stale }
    }

    private func result(for request: ReturnRequest, context: PlannerAvailability, now: Date) throws -> ReturnOptions {
        try access()
        return try ReturnSearch(tasks: db.all(WorkItem.self), projects: db.all(Project.self),
                                windows: db.all(ReturnWindow.self), sessions: db.all(FocusSession.self),
                                dispatch: db.all(DispatchPlan.self), hours: WorkHours.active(in: db),
                                planner: planner, context: context, now: now).find(request)
    }

    public func options(_ request: ReturnRequest, context: PlannerAvailability = .init(), now: Date = Date()) throws -> ReturnOptions {
        try db.memoryRead { try result(for: request, context: context, now: now) }
    }

    public func review(_ request: ReturnRequest, pair: ReturnPair, context: PlannerAvailability = .init(),
                       acceptLate: Bool = false, now: Date = Date()) throws -> Review {
        try db.memoryRead {
            let current = try result(for: request, context: context, now: now)
            guard current.permits(pair, acceptLate: acceptLate) else { throw stale }
            let version = try stamp([request.launch.id, request.check.id])
            return Review(request: request, pair: pair, launchOrigin: current.launchOrigin,
                          checkOrigin: current.checkOrigin, inProgress: current.inProgress,
                          stamp: version, context: context, acceptLate: acceptLate,
                          checkpoint: .init(database: db, instant: now, calendar: planner.calendar))
        }
    }

    @discardableResult
    public func reserve(_ review: Review, context: PlannerAvailability = .init(), now: Date? = nil) throws -> Receipt {
        let request = review.request, pair = review.pair, previous = request.replacing
        guard context == review.context, db.url == review.checkpoint.database.url else { throw stale }
        let instant = now ?? Date()
        var checkpoint = review.checkpoint
        if !checkpoint.current(in: db, at: instant, planner: planner) {
            let fresh = try self.review(request, pair: pair, context: context, acceptLate: review.acceptLate, now: instant)
            guard fresh.stamp == review.stamp, fresh.inProgress == review.inProgress,
                  fresh.launchOrigin == review.launchOrigin, fresh.checkOrigin == review.checkOrigin else { throw stale }
            checkpoint = fresh.checkpoint
        }
        return try db.transaction {
            try access()
            let latest = now ?? Date()
            guard checkpoint.current(in: db, at: latest, planner: planner),
                  try stamp([request.launch.id, request.check.id]) == review.stamp,
                  pair.check.start >= latest, review.inProgress || pair.launch.start >= latest,
                  review.inProgress || (previous?.launch.start ?? .distantFuture) > latest else { throw stale }
            var originals = [WorkItem](), created = Set<UUID>()
            func book(_ choice: ReturnRequest.Choice, slot: ReturnPair.Slot,
                      origin: ReturnWindow.Visit.Origin) throws -> ReturnWindow.Visit {
                let day = planner.calendar.startOfDay(for: slot.start)
                let minute = planner.minute(of: slot.start)
                switch choice {
                case .create(let id, _, let minutes):
                    guard try db.get(WorkItem.self, id: id) == nil else { throw stale }
                    var task = WorkItem(title: choice.title)
                    task.id = id
                    task.duration = minutes
                    task.day = day
                    task.minute = minute
                    task.createdAt = Date(timeIntervalSince1970: floor(latest.timeIntervalSince1970))
                    try db.storeTask(task)
                    created.insert(id)
                case .existing(let item):
                    guard try db.get(WorkItem.self, id: item.id) == item else { throw stale }
                    if !item.belongs(to: day, calendar: planner.calendar) || item.minute != minute {
                        guard origin != .fixed else { throw stale }
                        let updated = PlannerChange(item, day: day, minute: minute)
                        originals.append(item)
                        try db.storeTask(updated.after)
                    }
                }
                guard let version = try db.proposalSequence(WorkItem.self, id: choice.id) else { throw stale }
                return .init(id: choice.id, start: slot.start, duration: slot.duration, origin: origin, version: version)
            }
            let first = try book(request.launch, slot: pair.launch, origin: review.launchOrigin)
            let second = try book(request.check, slot: pair.check, origin: review.checkOrigin)
            let saved = ReturnWindow(id: previous?.id ?? UUID(), revision: UUID(), launch: first, check: second,
                                     processMinutes: request.processMinutes, graceMinutes: request.graceMinutes,
                                     nextDay: request.nextDay, zone: planner.calendar.timeZone.identifier,
                                     actualReady: previous?.actualReady, shareCounts: previous?.shareCounts ?? false)
            try db.save(saved)
            return try receipt(saved: saved, previous: previous, originals: originals, created: created,
                               previousTasks: review.stamp.tasks, context: context)
        }
    }

    private func receipt(saved: ReturnWindow?, previous: ReturnWindow?, originals: [WorkItem] = [],
                         created: Set<UUID> = [], previousTasks: [UUID: Int64] = [:],
                         context: PlannerAvailability? = nil) throws -> Receipt {
        guard let window = saved ?? previous else { throw stale }
        let sequence = try db.proposalSequence(ReturnWindow.self, id: window.id)
        return try .init(saved: saved, previous: previous, originals: originals, created: created,
                         previousTasks: previousTasks, final: stamp(window.taskIDs), context: context, written: sequence)
    }

    /// Clear only the association. A deleted or edited task is never restored.
    @discardableResult
    public func detach(_ window: ReturnWindow) throws -> Receipt {
        try db.transaction {
            try current(window)
            try db.delete(ReturnWindow.self, id: window.id)
            return try receipt(saved: nil, previous: window)
        }
    }

    @discardableResult
    public func share(_ window: ReturnWindow, allow: Bool) throws -> Receipt {
        try db.transaction {
            try current(window)
            var edited = window
            edited.revision = UUID()
            edited.shareCounts = allow
            try db.save(edited)
            return try receipt(saved: edited, previous: window)
        }
    }

    /// A human observation, independent of either task's completion.
    /// Recording or clearing it never moves the return appointment.
    @discardableResult
    public func ready(_ window: ReturnWindow, clear: Bool = false, now: Date = Date()) throws -> Receipt {
        try db.transaction {
            try current(window)
            let first = try db.get(WorkItem.self, id: window.launch.id)
            let last = try db.get(WorkItem.self, id: window.check.id)
            guard window.zone == planner.calendar.timeZone.identifier,
                  window.launch.matches(first, planner: planner), window.check.matches(last, planner: planner),
                  last?.isDone == false, window.launch.end <= now, clear == (window.actualReady != nil) else {
                throw DaymarkError("Check both visits. Record readiness after setup, while the return is still open.")
            }
            var edited = window
            edited.revision = UUID()
            edited.actualReady = clear ? nil : Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
            try db.save(edited)
            return try receipt(saved: edited, previous: window)
        }
    }

    /// Restore only schedule fields this reservation owned. Tasks created here
    /// stay in the Inbox. Pre-existing timed visits stay exactly where they were.
    @discardableResult
    public func release(_ window: ReturnWindow, context: PlannerAvailability = .init(), now: Date = Date()) throws -> Receipt {
        try db.transaction {
            try current(window)
            guard window.launch.start > now, window.actualReady == nil,
                  window.zone == planner.calendar.timeZone.identifier,
                  !(try db.all(FocusSession.self)).contains(where: { $0.active && $0.taskID.map(window.taskIDs.contains) == true }) else {
                throw DaymarkError("Keep the visits in Planner. A session started, the time zone changed or readiness was recorded.")
            }
            let before = try stamp(window.taskIDs)
            let moving = [window.launch, window.check].filter { $0.origin != .fixed }
            if !moving.isEmpty {
                for dependent in try db.all(WorkItem.self) where !dependent.isDone && dependent.minute != nil {
                    guard !window.taskIDs.contains(dependent.id),
                          let visit = moving.first(where: { dependent.waitsFor.contains($0.id) }) else { continue }
                    guard let sequence = try db.proposalSequence(WorkItem.self, id: dependent.id),
                          sequence <= visit.version else {
                        throw DaymarkError("A later booking now depends on a visit. Check its prerequisites or remove only the link.")
                    }
                }
            }
            var originals = [WorkItem]()
            for visit in [window.launch, window.check] {
                guard let item = try db.get(WorkItem.self, id: visit.id), before.tasks[visit.id] == visit.version,
                      visit.matches(item, planner: planner), !item.isDone else {
                    throw DaymarkError("A reserved task changed. Remove just the link to keep your edits.")
                }
                if visit.origin == .fixed { continue }
                var restored = item
                restored.minute = nil
                if visit.origin != .dated { restored.day = nil }
                originals.append(item)
                try db.storeTask(restored)
            }
            try db.delete(ReturnWindow.self, id: window.id)
            return try receipt(saved: nil, previous: window, originals: originals, previousTasks: before.tasks, context: context)
        }
    }

    /// Refuse intervening changes even when the task values were later
    /// restored. Only Undo of the original reservation can remove new tasks.
    public func undo(_ receipt: Receipt, context: PlannerAvailability = .init(), now: Date = Date()) throws {
        try db.transaction {
            try access()
            guard let window = receipt.saved ?? receipt.previous,
                  try db.get(ReturnWindow.self, id: window.id) == receipt.saved,
                  try stamp(window.taskIDs) == receipt.final,
                  receipt.context == nil || receipt.context == context else { throw stale }
            if receipt.context != nil {
                if let previous = receipt.previous, previous.launch.start <= now,
                   receipt.saved?.launch.start != previous.launch.start { throw stale }
                if let current = receipt.saved, current.launch.start <= now,
                   receipt.previous?.launch.start != current.launch.start { throw stale }
                if let current = receipt.saved, current.check.start <= now { throw stale }
            }
            if receipt.saved != nil { try db.delete(ReturnWindow.self, id: window.id) }
            if !receipt.created.isEmpty {
                guard let written = receipt.written else { throw stale }
                try db.checkProposalLinks(to: receipt.created, after: written)
                try Triage(database: db).ensureUnlinked(receipt.created)
                for id in receipt.created { try db.delete(WorkItem.self, id: id) }
            }
            for item in receipt.originals { try db.storeTask(item) }
            if var previous = receipt.previous {
                // A valid release must still work after undoing a move.
                // Never refresh the token of a visit that was already stale.
                func restored(_ visit: ReturnWindow.Visit) throws -> ReturnWindow.Visit {
                    guard receipt.previousTasks[visit.id] == visit.version,
                          let version = try db.proposalSequence(WorkItem.self, id: visit.id) else { return visit }
                    return visit.stamped(version)
                }
                previous.launch = try restored(previous.launch)
                previous.check = try restored(previous.check)
                previous.revision = UUID()
                try db.save(previous)
            }
        }
    }
}
