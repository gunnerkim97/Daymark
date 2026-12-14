import Foundation

private struct TrialPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

private struct TrialAccess {
    let agents: Bool
    let exclusions: Set<MemorySourceKey>

    init(_ db: Database, checkingRuns: Bool) throws {
        let off = try db.all(TrialPreferences.self, limit: 1).first?.disabled ?? []
        guard !off.contains("trials") else { throw DaymarkError("Turn on Blind trials in Settings.") }
        agents = !off.contains("agents")
        exclusions = agents && checkingRuns ? try MemoryPolicy.current(db).exclusions : []
    }

    func allows(_ run: AgentRun) -> Bool {
        agents && !exclusions.contains(.init(run)) && TrialService.eligible(run)
    }
}

/// This value is for an explicit pre-approval preview only. Never persist it.
public struct TrialRunReview: Sendable, Equatable {
    public let run: AgentRun
    public let input: String
    public let candidate: TrialCandidate
    fileprivate let link: TrialRun
}

/// The grading view receives text in display order with no source or usage metadata.
public struct BlindPair: Sendable {
    public let index: Int
    public let id: UUID
    public let input, a, b: String
    public let expectation: String?
    public let checks: [TrialCheck]
    public let grade: TrialGrade?
    public let previous: TrialGrade?
}

public struct TrialService: Sendable {
    let db: Database
    public init(_ database: Database) { db = database }

    private var stale: DaymarkError { DaymarkError("The trial changed elsewhere. Reopen it before continuing.") }
    private var unavailable: DaymarkError { DaymarkError("An answer changed or access ended. Review the sources again.") }

    public static func eligible(_ run: AgentRun) -> Bool {
        run.status == .completed && !run.reviewedMemoryRun && run.memoryReceiptID == nil &&
        run.maskedDraft != true && run.diaryAssist != true && run.comparison == nil &&
        run.output.utf8.count <= TrialPlan.textLimit && !run.output.agentTrimmed.isEmpty
    }

    public func preview(_ id: UUID, input: String, candidate: TrialCandidate) throws -> TrialRunReview {
        try db.memoryRead {
            let access = try TrialAccess(db, checkingRuns: true)
            guard !candidate.name.agentTrimmed.isEmpty, !input.agentTrimmed.isEmpty else {
                throw DaymarkError("Name this candidate and enter the case input before choosing a run.")
            }
            guard let run = try db.get(AgentRun.self, id: id), access.allows(run),
                  try db.get(WorkerSummary.self, id: id) == nil,
                  let sequence = try db.proposalSequence(AgentRun.self, id: id) else { throw unavailable }
            try run.usage.validate()
            let link = TrialRun(id: id, sequence: sequence, fingerprint: try AnswerComparison.signature(run))
            return TrialRunReview(run: run, input: input, candidate: candidate, link: link)
        }
    }

    public func approve(_ review: TrialRunReview) throws -> TrialAnswer {
        let fresh = try preview(review.run.id, input: review.input, candidate: review.candidate)
        guard fresh == review else { throw unavailable }
        return TrialAnswer(.run(fresh.link), input: review.input, candidate: review.candidate)
    }

    /// A row sequence detects a rewrite even if a second edit restores the same bytes.
    private func resolve(_ refs: [TrialRun]) throws -> [UUID: AgentRun] {
        let access = try TrialAccess(db, checkingRuns: !refs.isEmpty)
        guard access.agents else { return [:] }
        var result = [UUID: AgentRun]()
        for ref in refs {
            guard try db.proposalSequence(AgentRun.self, id: ref.id) == ref.sequence,
                  let run = try db.get(AgentRun.self, id: ref.id), access.allows(run),
                  try db.get(WorkerSummary.self, id: ref.id) == nil,
                  try AnswerComparison.signature(run) == ref.fingerprint else { continue }
            result[ref.id] = run
        }
        return result
    }

    public func source(_ ref: TrialRun) throws -> AgentRun? {
        try db.memoryRead { try resolve([ref])[ref.id] }
    }

    private func current(_ trial: BlindTrial) throws {
        guard try db.get(BlindTrial.self, id: trial.id) == trial else { throw stale }
    }

    private func read(_ trial: BlindTrial) throws -> TrialReport {
        TrialReport(trial: trial, sources: try resolve(trial.plan.references))
    }

    public func report(_ trial: BlindTrial) throws -> TrialReport {
        try db.memoryRead {
            try current(trial)
            return try read(trial)
        }
    }

    public func pair(_ trial: BlindTrial, caseID: UUID) throws -> BlindPair {
        try db.memoryRead {
            try current(trial)
            guard trial.phase == .grading, let i = trial.plan.cases.firstIndex(where: { $0.id == caseID }),
                  trial.first.indices.contains(i) else { throw stale }
            let item = trial.plan.cases[i]
            let refs = [item.baseline?.reference, item.challenger?.reference].compactMap { $0 }
            let sources = try resolve(refs)
            func answer(_ side: TrialArm) throws -> String {
                guard let answer = item[side], answer.matches(item.input, candidate: trial.plan[side]) else { throw unavailable }
                switch answer.source {
                case .supplied(let text, _): return text
                case .run(let ref):
                    guard let source = sources[ref.id] else { throw unavailable }
                    return source.output
                case .failed: throw unavailable
                }
            }
            let arm = trial.first[i]
            let grade = trial.grade(for: item.id)
            let previous = trial.events.last { $0.caseID == item.id && $0.grade != nil && $0.grade != grade }?.grade
            return try BlindPair(index: i, id: item.id, input: item.input, a: answer(arm), b: answer(arm.other),
                                 expectation: item.expectation, checks: trial.plan.checks, grade: grade, previous: previous)
        }
    }

    private func write(_ trial: BlindTrial) throws -> BlindTrial {
        var next = trial
        next.revision = UUID()
        next.updatedAt = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        if next.phase == .revealed, next.revealedAt == nil { next.revealedAt = next.updatedAt }
        try db.save(next)
        return next
    }

    @discardableResult
    public func save(_ plan: TrialPlan, replacing previous: BlindTrial? = nil) throws -> BlindTrial {
        try plan.validate()
        return try db.transaction {
            var trial = previous ?? BlindTrial(plan)
            if let previous {
                try current(previous)
                guard previous.phase == .draft else { throw stale }
            }
            trial.plan = plan
            let refs = plan.references
            guard try resolve(refs).count == refs.count else { throw unavailable }
            return try write(trial)
        }
    }

    @discardableResult
    public func start(_ draft: BlindTrial) throws -> BlindTrial {
        try db.transaction {
            try current(draft)
            guard draft.phase == .draft else { throw stale }
            try draft.plan.validate()
            let report = try read(draft)
            guard report.cases(.outcome(.changed)).isEmpty else {
                throw DaymarkError("Replace changed answers or mark them missing before freezing this trial.")
            }
            let ready = report.cases(.outcome(.ready))
            guard !ready.isEmpty else { throw DaymarkError("Supply two answers for at least one case.") }
            var trial = draft
            trial.phase = .grading
            trial.first = trial.plan.cases.map { _ in Bool.random() ? .baseline : .challenger }
            var next = Bool.random() ? TrialArm.baseline : .challenger
            for row in ready.shuffled() {
                trial.first[row.index] = next
                next = next.other
            }
            return try write(trial)
        }
    }

    @discardableResult
    public func grade(_ grade: TrialGrade?, caseID: UUID, in trial: BlindTrial, now: Date = Date()) throws -> BlindTrial {
        try db.transaction {
            let pair = try pair(trial, caseID: caseID)
            if case .scored = grade, grade?.verdict(pair.checks) == nil {
                throw DaymarkError("Mark both answers on every check.")
            }
            guard pair.grade != grade else { return trial }
            guard trial.events.count < 2_048 else { throw DaymarkError("The grade history is full.") }
            var next = trial
            next.events.append(.init(id: UUID(), caseID: caseID,
                                     date: Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)), grade: grade))
            return try write(next)
        }
    }

    @discardableResult
    public func reveal(_ reviewed: TrialReport) throws -> BlindTrial {
        try db.transaction {
            var trial = reviewed.trial
            try current(trial)
            let fresh = try read(trial)
            guard trial.phase == .grading, fresh.rows.map(\.outcome) == reviewed.rows.map(\.outcome) else { throw stale }
            guard fresh.cases(.outcome(.ready)).isEmpty else {
                throw DaymarkError("Score or skip each available pair before revealing the candidates.")
            }
            trial.unavailableAtReveal = fresh.cases(.outcome(.changed)).map(\.id)
            trial.phase = .revealed
            return try write(trial)
        }
    }

    @discardableResult
    public func share(_ reviewed: TrialSummary?, in trial: BlindTrial) throws -> BlindTrial {
        try db.transaction {
            try current(trial)
            _ = try TrialAccess(db, checkingRuns: false)
            guard trial.phase == .revealed else { throw stale }
            if let reviewed {
                guard reviewed.unavailable == 0, try read(trial).summary == reviewed else { throw stale }
            }
            var next = trial
            next.approved = reviewed
            return try write(next)
        }
    }

    public func sharedSummary(id: UUID) throws -> TrialSummary {
        let denied = DaymarkError("No approved summary is available for this ID.")
        return try db.memoryRead {
            guard let trial = try db.get(BlindTrial.self, id: id), let approved = trial.approved,
                  approved.unavailable == 0, trial.phase == .revealed,
                  (try? read(trial).summary) == approved else { throw denied }
            return approved
        }
    }

    public struct Removal: Sendable { fileprivate let value: BlindTrial }
    public func remove(_ trial: BlindTrial) throws -> Removal {
        try db.transaction {
            _ = try TrialAccess(db, checkingRuns: false)
            try current(trial)
            try db.delete(BlindTrial.self, id: trial.id)
            return Removal(value: trial)
        }
    }

    @discardableResult
    public func undo(_ removal: Removal) throws -> BlindTrial {
        try db.transaction {
            _ = try TrialAccess(db, checkingRuns: false)
            var value = removal.value
            guard try db.get(BlindTrial.self, id: value.id) == nil else { throw stale }
            value.approved = nil
            return try write(value)
        }
    }
}
