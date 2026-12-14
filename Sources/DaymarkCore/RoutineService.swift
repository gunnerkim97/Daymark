import Foundation
import CryptoKit

/// Every run is claimed in a short database transaction before asynchronous work starts.
/// An overlapping timer or another process sees the same claim and next due time.
public final class RoutineService: Sendable {
    public let database: Database
    private let agentsEnabled: Bool
    private let deferModelJobs: Bool
    private let fetch: @Sendable (URLRequest) async throws -> Data
    private let agents: AgentService

    public convenience init(database: Database, agentsEnabled: Bool = true, deferModelJobs: Bool = false) {
        self.init(database: database, agentsEnabled: agentsEnabled, deferModelJobs: deferModelJobs, agents: AgentService(database: database),
                  fetch: { try await RoutineFeeds.fetch($0) })
    }

    init(database: Database, agentsEnabled: Bool = true, deferModelJobs: Bool = false, agents: AgentService? = nil,
         fetch: @escaping @Sendable (URLRequest) async throws -> Data) {
        self.database = database
        self.deferModelJobs = deferModelJobs
        self.agentsEnabled = agentsEnabled
        self.fetch = fetch
        self.agents = agents ?? AgentService(database: database)
    }

    private func profileSignature(_ routine: Routine) throws -> String {
        guard agentsEnabled else { throw DaymarkError("Enable Agents in Settings to run this prompt.") }
        guard let id = routine.profileID, let profile = try database.get(AgentProfile.self, id: id) else {
            throw DaymarkError("Choose a saved agent connection.")
        }
        try profile.validate()
        let fields = [profile.id.uuidString, profile.provider.rawValue, profile.endpoint, profile.model]
        let bytes = try JSONEncoder().encode(fields)
        return Data(SHA256.hash(data: bytes)).base64EncodedString()
    }

    /// Guard authored settings and deletion, allowing completed background
    /// checks to advance runtime state. save(_:now:) merges the latest IDs and
    /// due time in the same transaction. A running job still blocks edits.
    @discardableResult
    public func save(_ value: Routine, replacing original: Routine?, now: Date = Date()) throws -> Routine {
        try database.transaction {
            let stored = try database.get(Routine.self, id: value.id)
            switch (stored, original) {
            case (nil, nil): break
            case let (.some(latest), .some(previous)) where latest.sameConfiguration(as: previous): break
            default:
                throw DaymarkError("The routine was changed or removed. Reopen it before saving your edits.")
            }
            return try save(value, now: now)
        }
    }

    @discardableResult
    public func save(_ value: Routine, now: Date = Date()) throws -> Routine {
        try database.transaction {
            var routine = value
            let previous = try database.get(Routine.self, id: routine.id)
            guard previous?.status != .running else { throw DaymarkError("Wait for the current run to finish.") }
            routine.title = routine.title.trimmingCharacters(in: .whitespacesAndNewlines)
            routine.source = routine.source.trimmingCharacters(in: .whitespacesAndNewlines)
            routine.prompt = routine.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !routine.title.isEmpty, routine.title.count <= 120 else {
                throw DaymarkError("Give the routine a name of up to 120 characters.")
            }
            let next = try routine.next(after: now)
            try routine.prepareFeeds(previous: previous)
            if routine.action == .agent {
                routine.profileSignature = try profileSignature(routine)
                _ = try agents.message(for: .init(prompt: routine.prompt, profileID: routine.profileID, taskID: routine.taskID))
            } else {
                routine.prompt = ""
                routine.taskID = nil
                routine.profileID = nil
                routine.profileSignature = nil
            }

            let sameSource = previous?.action == routine.action && previous?.sources == routine.sources
                && previous?.feedRule == routine.feedRule
            let sameWork = sameSource && previous?.prompt == routine.prompt && previous?.taskID == routine.taskID
                && previous?.profileSignature == routine.profileSignature
            routine.lastRun = sameWork ? previous?.lastRun : nil
            routine.summary = sameWork ? previous?.summary ?? "" : ""
            routine.status = sameWork ? previous?.status ?? .ready : .ready
            routine.latestRunID = sameWork ? previous?.latestRunID : nil
            let preserve = sameWork && previous?.enabled == true && previous?.schedule == routine.schedule
                && previous?.timeZoneID == routine.timeZoneID
            routine.nextRun = routine.enabled ? (preserve ? previous?.nextRun ?? next : next) : nil
            try database.save(routine)
            return routine
        }
    }

    public func setEnabled(_ enabled: Bool, id: UUID, now: Date = Date()) throws {
        try database.transaction {
            var routine = try get(id)
            guard routine.enabled != enabled else { return }
            if enabled, routine.action == .agent {
                guard try profileSignature(routine) == routine.profileSignature else {
                    throw DaymarkError("The connection changed. Review and save the routine before resuming.")
                }
            }
            routine.enabled = enabled
            routine.nextRun = enabled ? try routine.next(after: now) : nil
            try database.save(routine)
        }
    }

    public func delete(_ id: UUID) throws {
        try database.transaction {
            guard try get(id).status != .running else { throw DaymarkError("Wait for this run to finish before deleting the routine.") }
            for run in try database.all(RoutineRun.self) where run.routineID == id {
                try database.delete(RoutineRun.self, id: run.id)
            }
            try database.delete(Routine.self, id: id)
        }
    }

    private func get(_ id: UUID) throws -> Routine {
        guard let value = try database.get(Routine.self, id: id) else { throw DaymarkError("This routine no longer exists.") }
        return value
    }

    /// Call periodically. Coalesce missed occurrences to one run and bound concurrent downloads.
    public func tick(at now: Date = Date()) async {
        guard let all = try? database.all(Routine.self) else { return }
        var due = [UUID]()
        for routine in all {
            if deferModelJobs && routine.action == .agent { continue }
            if routine.status == .running {
                try? recover(routine, now: now)
            } else if routine.enabled, let next = routine.nextRun, next <= now {
                due.append(routine.id)
            }
        }
        await withTaskGroup(of: Void.self) { group in
            for (i, id) in due.enumerated() {
                if Task.isCancelled { break }
                if i >= 3 { await group.next() }
                group.addTask { [self] in
                    do { _ = try await execute(id, now: now, scheduled: true) }
                    catch { try? recordSchedulingError(id, message: error.localizedDescription, now: now) }
                }
            }
        }
    }

    /// Manual runs also work while paused and preserve a future scheduled occurrence.
    @discardableResult
    public func run(_ id: UUID, now: Date = Date()) async throws -> RoutineRun {
        guard let run = try await execute(id, now: now, scheduled: false) else {
            throw DaymarkError("This routine is already running.")
        }
        return run
    }

    private func claim(_ id: UUID, now: Date, scheduled: Bool) throws -> (Routine, RoutineRun)? {
        try database.transaction {
            var routine = try get(id)
            guard routine.status != .running else { return nil }
            guard !deferModelJobs || routine.action != .agent else { return nil }
            let due = routine.enabled && (routine.nextRun ?? .distantFuture) <= now
            guard !scheduled || due else { return nil }
            let run = RoutineRun(routineID: id, startedAt: now, scheduled: scheduled)
            if due {
                var upcoming = try routine.next(after: now)
                if case .interval(let minutes) = routine.schedule, let prior = routine.nextRun {
                    let period = TimeInterval(minutes * 60)
                    upcoming = prior.addingTimeInterval((floor(now.timeIntervalSince(prior) / period) + 1) * period)
                }
                routine.nextRun = upcoming
            }
            routine.lastRun = now
            routine.latestRunID = run.id
            routine.status = .running
            routine.summary = "Running"
            try database.save(routine)
            try database.save(run)
            return (routine, run)
        }
    }

    /// Explicit public preview. No claim, schedule, history, or stored note changes.
    public func readFeeds(_ draft: Routine) async throws -> RoutineFeedBatch {
        var job = draft
        let current = try database.get(Routine.self, id: draft.id)
        try job.prepareFeeds(previous: current)
        job.latestRunID = current?.latestRunID
        job.status = current?.status ?? .ready
        return try await batch(job)
    }

    private func batch(_ job: Routine) async throws -> RoutineFeedBatch {
        // Validate the entire request set before contacting any host.
        let inputs = try job.checkedSources()
        _ = try job.filters.validated(for: job.action)
        var captures = [RoutineFeedBatch.Capture]()
        // Sequential per routine keeps the scheduler's three-request limit.
        for input in inputs {
            try Task.checkCancellation()
            var single = job
            single.source = input
            do {
                let data = try await fetch(RoutineFeeds.request(for: single))
                try Task.checkCancellation()
                captures.append(.init(entries: try RoutineFeeds.entries(data, for: single), issue: nil))
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                let message = String(error.localizedDescription.prefix(240))
                captures.append(.init(entries: [], issue: message))
            }
        }
        try Task.checkCancellation()
        return RoutineFeedBatch(job: job, captures: captures)
    }

    private func execute(_ id: UUID, now: Date, scheduled: Bool) async throws -> RoutineRun? {
        guard let (job, run) = try claim(id, now: now, scheduled: scheduled) else { return nil }
        let result: RoutineResult
        do {
            try Task.checkCancellation()
            switch job.action {
            case .dayPlan, .wrapUp:
                result = RoutineDigest.tasks(job, items: try database.all(WorkItem.self), at: now)
            case .feed, .githubStars:
                let preview = try await batch(job).preview()
                try Task.checkCancellation()
                result = RoutineDigest.feed(job, preview: preview, at: now)
            case .agent:
                let agentID = try database.transaction {
                    guard try profileSignature(job) == job.profileSignature else {
                        throw DaymarkError("The connection changed. Review and save the routine before running it.")
                    }
                    let request = AgentRequest(prompt: job.prompt, profileID: job.profileID, taskID: job.taskID)
                    let worker = try agents.prepare(request)
                    var attached = run
                    attached.agentRunID = worker.id
                    try database.save(attached)
                    return worker.id
                }
                let output = try await agents.execute(agentID)
                result = RoutineResult(summary: output.summary, failed: output.status != .completed)
            }
        } catch {
            let message = error is CancellationError ? "Interrupted before completion" : error.localizedDescription
            result = RoutineResult(summary: String(message.prefix(400)), failed: true)
        }
        return try finish(run, result: result, now: max(now, Date()))
    }

    private func finish(_ claimed: RoutineRun, result: RoutineResult, now: Date) throws -> RoutineRun {
        try database.transaction {
            var job = try get(claimed.routineID)
            guard var run = try database.get(RoutineRun.self, id: claimed.id) else { throw DaymarkError("Run history is missing.") }
            guard job.latestRunID == run.id, run.status == .running else { return run }
            if let note = result.note {
                try database.save(note)
                run.noteID = note.id
            }
            if let preview = result.preview {
                run.sourceReports = preview.reports
                if !result.failed { preview.remember(in: &job) }
            }
            run.entryCount = result.count
            run.summary = result.summary
            run.finishedAt = now
            run.status = result.failed ? .failed : (result.preview?.errors ?? 0) > 0 ? .partial : .succeeded
            job.status = run.status
            job.summary = result.summary
            try database.save(run)
            try database.save(job)
            return run
        }
    }

    private func recover(_ routine: Routine, now: Date) throws {
        guard let id = routine.latestRunID, let run = try database.get(RoutineRun.self, id: id) else { return }
        let ownerGone = run.ownerProcessID > 0 && kill(run.ownerProcessID, 0) != 0 && errno == ESRCH
        guard ownerGone || now.timeIntervalSince(run.startedAt) > 1800 else { return }
        var result = RoutineResult(summary: "Interrupted before completion. Review this run before retrying.", failed: true)
        if let agentID = run.agentRunID, let output = try database.get(AgentRun.self, id: agentID), output.status.isTerminal {
            result = RoutineResult(summary: output.summary, failed: output.status != .completed)
        }
        _ = try finish(run, result: result, now: now)
    }

    private func recordSchedulingError(_ id: UUID, message: String, now: Date) throws {
        try database.transaction {
            var job = try get(id)
            guard job.status != .running, job.enabled, (job.nextRun ?? .distantFuture) <= now else { return }
            job.enabled = false
            job.nextRun = nil
            job.status = .failed
            job.summary = message
            try database.save(job)
        }
    }
}
