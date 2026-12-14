import Foundation

public struct TrialScore: Codable, Equatable, Sendable {
    public let passed: [Bool]
    public let criticalError: Bool
    public init(_ marks: [Bool], criticalError: Bool = false) {
        passed = marks
        self.criticalError = criticalError
    }
    public var points: Int { passed.filter { $0 }.count }
    public func disqualified(by checks: [TrialCheck]) -> Bool {
        criticalError || zip(passed, checks).contains { !$0.0 && $0.1.required }
    }
}

public enum TrialVerdict: String, Sendable {
    case a, b, tie, neither
    public var label: String {
        switch self {
        case .a: "A wins"
        case .b: "B wins"
        case .tie: "Tie"
        case .neither: "Both disqualified"
        }
    }
}

public enum TrialGrade: Codable, Equatable, Sendable {
    case scored(a: TrialScore, b: TrialScore)
    case abstain
    case identified

    public func verdict(_ checks: [TrialCheck]) -> TrialVerdict? {
        guard case let .scored(a, b) = self, a.passed.count == checks.count, b.passed.count == checks.count else { return nil }
        let badA = a.disqualified(by: checks), badB = b.disqualified(by: checks)
        if badA || badB { return badA && badB ? .neither : (badA ? .b : .a) }
        if a.points == b.points { return .tie }
        return a.points > b.points ? .a : .b
    }
}

public struct TrialGradeEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let caseID: UUID
    public let date: Date
    /// Clearing a grade appends a nil event. Earlier marks remain auditable.
    public let grade: TrialGrade?
}

public enum TrialOutcome: String, CaseIterable, Sendable {
    case ready, graded, win, loss, tie, rejected, abstained, identified, missing, failed, changed

    public var label: String {
        switch self {
        case .ready: "Ready"
        case .graded: "Scored"
        case .win: "Wins"
        case .loss: "Losses"
        case .tie: "Ties"
        case .rejected: "Both out"
        case .abstained: "Abstained"
        case .identified: "Identity shown"
        case .missing: "Missing"
        case .failed: "Failed"
        case .changed: "Unavailable"
        }
    }
    public var incomplete: Bool { self == .missing || self == .failed || self == .changed }
    public var decisive: Bool { self == .win || self == .loss }
    public var scored: Bool { decisive || self == .tie || self == .rejected || self == .graded }
}

/// This closed schema is also the complete payload of the optional tool.
public struct TrialSummary: Codable, Equatable, Sendable {
    public let cases, challengerWins, baselineWins, ties, bothDisqualified: Int
    public let abstained, identityShown, missing, failed, unavailable: Int

    public var counts: [(TrialOutcome, Int)] {
        [(.win, challengerWins), (.loss, baselineWins), (.tie, ties), (.rejected, bothDisqualified),
         (.abstained, abstained), (.identified, identityShown), (.missing, missing),
         (.failed, failed), (.changed, unavailable)]
    }
}

public struct TrialRow: Identifiable, Sendable {
    public let id: UUID
    public let index: Int
    public let outcome: TrialOutcome
    public let baselineScore: TrialScore?
    public let challengerScore: TrialScore?
    public let baselineUsage: AgentUsage?
    public let challengerUsage: AgentUsage?

    public func usage(_ side: TrialArm) -> AgentUsage? { side == .baseline ? baselineUsage : challengerUsage }
    public func score(_ side: TrialArm) -> TrialScore? { side == .baseline ? baselineScore : challengerScore }
}

public enum TrialFilter: Equatable, Hashable, Sendable {
    case all, scored, decisive, incomplete, reviewed
    case outcome(TrialOutcome)
    case regressed(Int), improved(Int), disqualified(TrialArm)
    case tokens(TrialArm), cost(TrialArm)

    public var label: String {
        switch self {
        case .all: "All cases"
        case .scored: "Scored"
        case .decisive: "Decided"
        case .incomplete: "Incomplete"
        case .reviewed: "Reviewed"
        case .outcome(let result): result.label
        case .regressed(let i): "Worse on check \(i + 1)"
        case .improved(let i): "Better on check \(i + 1)"
        case .disqualified(let side): "\(side.label) out"
        case .tokens(let side): "\(side.label) tokens"
        case .cost(let side): "\(side.label) cost"
        }
    }
}

/// Rows are the only basis for the widget, review desk, breakdown and approved summary.
/// While grading, scored rows carry neither usage nor scores in candidate order.
public struct TrialReport: Sendable {
    public let trial: BlindTrial
    public let rows: [TrialRow]

    public func cases(_ filter: TrialFilter) -> [TrialRow] {
        rows.filter { row in
            switch filter {
            case .all: return true
            case .incomplete: return row.outcome.incomplete
            case .scored: return row.outcome.scored
            case .decisive: return row.outcome.decisive
            case .reviewed: return !row.outcome.incomplete && row.outcome != .ready
            case .outcome(let result): return row.outcome == result
            case let .disqualified(side):
                return row.score(side)?.disqualified(by: trial.plan.checks) == true
            case .regressed(let index), .improved(let index):
                guard let b = row.baselineScore, let c = row.challengerScore, b.passed.indices.contains(index),
                      c.passed.indices.contains(index) else { return false }
                return b.passed[index] != c.passed[index] && (c.passed[index] == (filter == .improved(index)))
            case .tokens(let arm): return row.usage(arm)?.totalTokens != nil
            case .cost(let arm): return row.usage(arm)?.estimatedCostUSD != nil
            }
        }
    }

    /// Retest exactly this visible subset. The next draft has new case IDs
    /// and carries no source permissions or marks. Supplied answers and their
    /// measurements are included only for the explicit copy command.
    public func retest(_ filter: TrialFilter, includingSupplied: Bool = false) -> TrialPlan? {
        guard trial.phase == .revealed else { return nil }
        let selected = cases(filter)
        guard !selected.isEmpty else { return nil }
        var copy = trial.plan
        func copied(_ answer: TrialAnswer?) -> TrialAnswer? {
            guard includingSupplied, answer?.reference == nil else { return nil }
            return answer
        }
        copy.cases = selected.map { row in
            let original = trial.plan.cases[row.index]
            return TrialCase(input: original.input, expectation: original.expectation,
                             baseline: copied(original.baseline), challenger: copied(original.challenger))
        }
        return copy
    }

    public var summary: TrialSummary? {
        guard trial.phase == .revealed, cases(.outcome(.ready)).isEmpty else { return nil }
        func total(_ outcome: TrialOutcome) -> Int { cases(.outcome(outcome)).count }
        return .init(cases: rows.count, challengerWins: total(.win), baselineWins: total(.loss),
                     ties: total(.tie), bothDisqualified: total(.rejected), abstained: total(.abstained),
                     identityShown: total(.identified), missing: total(.missing), failed: total(.failed),
                     unavailable: total(.changed))
    }

    /// Wilson score interval, conditional on a decisive case. No estimate at zero.
    public var winInterval: ClosedRange<Double>? {
        let n = Double(cases(.decisive).count)
        guard n > 0 else { return nil }
        let p = Double(cases(.outcome(.win)).count) / n
        let z = 1.95996398454
        let divisor = 1 + z * z / n
        let center = (p + z * z / (2 * n)) / divisor
        let width = z * sqrt((p * (1 - p) + z * z / (4 * n)) / n) / divisor
        return max(0, center - width)...min(1, center + width)
    }

    init(trial: BlindTrial, sources: [UUID: AgentRun]) {
        self.trial = trial
        let plan = trial.plan
        rows = plan.cases.enumerated().map { index, item in
            let grade = trial.grade(for: item.id)
            let first = trial.firstArm(afterReveal: index)
            func status() -> TrialOutcome {
                if trial.unavailableAtReveal.contains(item.id) { return .changed }
                for arm in TrialArm.allCases {
                    guard let answer = item[arm] else { continue }
                    guard answer.matches(item.input, candidate: plan[arm]) else { return .changed }
                    if let ref = answer.reference, sources[ref.id] == nil { return .changed }
                }
                if item.baseline?.source == .failed || item.challenger?.source == .failed { return .failed }
                guard item.baseline != nil, item.challenger != nil else { return .missing }
                guard let grade else {
                    // Access restored after reveal cannot create a new blind opportunity.
                    return trial.phase == .revealed ? .changed : .ready
                }
                switch grade {
                case .abstain: return .abstained
                case .identified: return .identified
                case .scored:
                    guard let verdict = grade.verdict(plan.checks) else { return .changed }
                    guard let first else { return .graded }
                    switch verdict {
                    case .neither: return .rejected
                    case .tie: return .tie
                    case .a: return first == .challenger ? .win : .loss
                    case .b: return first == .challenger ? .loss : .win
                    }
                }
            }
            let outcome = status()
            func usage(_ side: TrialArm) -> AgentUsage? {
                guard first != nil, outcome != .changed else { return nil }
                switch item[side]?.source {
                case .supplied(_, let value): return value
                case .run(let ref): return sources[ref.id]?.usage
                default: return nil
                }
            }
            func score(_ side: TrialArm) -> TrialScore? {
                guard let first, outcome.scored, case let .scored(a, b) = grade else { return nil }
                return side == first ? a : b
            }
            return TrialRow(id: item.id, index: index, outcome: outcome,
                            baselineScore: score(.baseline), challengerScore: score(.challenger),
                            baselineUsage: usage(.baseline), challengerUsage: usage(.challenger))
        }
    }
}
