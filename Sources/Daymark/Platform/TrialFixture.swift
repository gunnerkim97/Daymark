#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum TrialFixture {
    static func sample(long: Bool) -> TrialPlan {
        let old = TrialCandidate("Aster Engine", instructions: "Private baseline process")
        let new = TrialCandidate("Birch Engine", instructions: "Private revised process")
        let prompts = [
            "Rename the contact field while preserving old addresses.",
            "Upgrade a project with an empty deadline.",
            "기존 일정을 보존하면서 시간대 변경하기",
            "Restore an archive created before tags existed.",
            "Import overlapping project histories.",
            "Read a project with a future schema version."
        ]
        let before = [
            "Rename the field and check a newly created contact.",
            "Write a default date. Check a fresh project.",
            "Open an older calendar in two time zones. Confirm that the original dates stay put, then test a second import.",
            "Import an old fixture twice and verify no duplicate tags.",
            "Review any conflicting project IDs.",
            "Keep the original. Report the newer format."
        ]
        let after = [
            "Migrate a contact fixture twice. Verify the address survives unchanged.",
            "Open an older project with no date. Confirm it stays empty after a second upgrade.",
            "새 일정에 시간대를 지정하고 날짜를 확인합니다.",
            "Run migration twice against an untagged backup. Compare the results.",
            "Keep both histories until someone resolves the overlap."
        ]
        let cases = prompts.indices.map { i in
            let suffix = long ? " 국내외 팀이 공유하는 복잡한 프로젝트의 일정을 검토하고 검증 결과를 기록합니다." : ""
            let input = prompts[i] + suffix
            let first = TrialAnswer.supplied(before[i], input: input, candidate: old, usage: .init(
                inputTokens: 45 + i * 23, outputTokens: i * 18 + 40, estimatedCostUSD: 0.12))
            let second = i < after.count ? TrialAnswer.supplied(after[i], input: input, candidate: new) : nil
            return TrialCase(input: input, baseline: first, challenger: second)
        }
        let title = long ? "Migration quality review and data protection checks for inherited workspaces 기존 워크스페이스 보존" : "Migration safeguards"
        let checks: [TrialCheck] = [
            .init(long ? "Does the answer test migration with a real fixture from an older schema? 이전 버전에서 이전을 검증합니까?" : "Tests an existing record?", required: true),
            .init("Checks a second import?")
        ]
        return TrialPlan(title: title, baseline: old, challenger: new, checks: checks, cases: cases)
    }

    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.trials.isEmpty else { return }
        let service = model.trialService
        var plan = sample(long: long)
        let pass = TrialScore([true, true]), miss = TrialScore([false, false])
        var result = try service.start(service.save(plan))
        for index in 0..<5 {
            let id = plan.cases[index].id
            let pair = try service.pair(result, caseID: id)
            let aIsNew: Bool
            if case .supplied(let value, _) = plan.cases[index].challenger?.source { aIsNew = pair.a == value }
            else { throw DaymarkError("Missing fixture answer.") }
            let decision: TrialGrade = aIsNew == (index < 2) ? .scored(a: pass, b: miss) : .scored(a: miss, b: pass)
            let grade: TrialGrade = index == 4 ? .abstain : (index == 3 ? .scored(a: pass, b: pass) : decision)
            result = try service.grade(grade, caseID: id, in: result)
        }
        _ = try service.reveal(service.report(result))
        plan.title = "Calendar import checks"
        plan.cases.removeLast()
        _ = try service.save(plan)
        plan.title = long ? "업그레이드 후 영구적으로 보관한 일정이 정확히 이전되는지 검토하기 Calendar import review" : "Upgrade review"
        let pending = try service.start(service.save(plan))
        _ = try service.grade(.abstain, caseID: plan.cases[0].id, in: pending)
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        let revealed = model.nextTrial(results: true)
        switch name {
        case "trialResults": model.go(.trials, id: revealed?.id)
        case "trialLosses": model.go(.trials, id: revealed?.id, section: .trialCases(.outcome(.loss)))
        case "trialQueue": model.openTrial(results: false)
        case "trialDraft": model.go(.trials, id: model.trials.first { $0.phase == .draft }?.id)
        default: model.go(.trials)
        }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        let item = BoardItem(.trials)
        if name == "trialCards" {
            let cards = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .glance).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .trialResults, size: .glance).frame(width: 234).panel(padding: 12)
                }
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .standard).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .trialResults, size: .standard).frame(width: 234).panel(padding: 12)
                }
                WidgetBody(item: item, style: .trialResults, size: .wide).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(cards), .zero)
        }
        if name == "trialLarge" {
            let cards = HStack(spacing: 12) {
                WidgetBody(item: item, style: .trialResults, size: .tall).frame(width: 234).panel(padding: 12)
                WidgetBody(item: item, style: .standard, size: .large).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(cards), .zero)
        }
        if name == "trialEditor" { return (AnyView(TrialEditor(sample(long: false))), .zero) }
        if name == "trialEntry" { return (AnyView(TrialEditor(sample(long: false), index: 0)), .zero) }
        if name == "trialFields" {
            return (AnyView(TrialImportedFields(plan: sample(long: false)).frame(width: 490, height: 410).padding(16)), .zero)
        }
        if name == "trialImport" { return (AnyView(TrialImportSheet()), .zero) }
        if name == "trialSettings" { return (AnyView(ModulePreview(module: .trials).frame(width: 280, height: 105).padding(16)), .zero) }
        if name == "trialReview", let trial = model.nextTrial(results: false) {
            return (AnyView(TrialGradingSheet(trial, caseID: trial.plan.cases[1].id)), .zero)
        }
        guard let shown = model.nextTrial(results: true), let report = try? model.trialService.report(shown) else { return nil }
        switch name {
        case "trialShare": return (AnyView(TrialShareSheet(report: report)), .zero)
        case "trialExport": return (AnyView(TrialExportSheet(report: report)), .zero)
        case "trialCase": return (AnyView(TrialCaseSheet(report: report, row: report.rows[2])), .zero)
        default: return nil
        }
    }
}
#endif
