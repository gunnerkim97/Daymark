#if DEBUG
import DaymarkCore
import SwiftUI

@MainActor
enum FileClaimFixture {
    @discardableResult
    static func install(_ model: Workspace, long: Bool = false) throws -> FileClaimIndex {
        guard model.isPreview else { throw DaymarkError("File claim fixtures require a preview workspace.") }
        let service = FileClaimService(database: model.db)
        let agent = AgentService(database: model.db)
        let task = model.tasks.first?.id
        let suffix = long ? " 편집기와 사이드바의 키보드 접근성을 테스트하는 작업자" : ""
        let names = ["Atlas", "Oak", "Wren"]
        let plans = ["Align the inspector columns", "Add keyboard navigation", "Test navigation shortcuts"]
        let spelling = ProcessInfo.processInfo.environment["DAYMARK_CLAIM_SPELLING"] == "1"
        let source = spelling ? "Views/설정.swift" : "Views/Shell.swift"
        let alternate = spelling ? source.decomposedStringWithCanonicalMapping : source
        let plansByWorker = [["Views/Panel.swift", source],
                             [alternate, "Tests/NavTests.swift"], ["Tests/NavTests.swift"]]
        var board = try service.save(name: long ? "주간 계획표와 디자인 시스템을 통합하는 작업 영역의 접근성 개선 프로젝트" : "Lighthouse")
        let prefix = long ? "기능/프로젝트 보기/접근성 테스트 및 키보드로 이동하기/" : ""
        for i in names.indices {
            let run = try agent.beginExternal(title: plans[i] + suffix, agent: names[i] + suffix, taskID: task)
            let paths = plansByWorker[i].map { prefix + $0 }
            let request = FileClaimRequest.submit(purpose: plans[i] + suffix, paths: paths)
            board = try service.apply(.request(request), on: board, to: FileClaimWorker(run),
                                      now: model.now.addingTimeInterval(i == 0 ? -48_000 : -80))
        }
        model.reload()
        return FileClaimIndex(board: board, runs: model.items(AgentRun.self), now: model.now)
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name.hasPrefix("claimWidget") || name.hasPrefix("claimOwners") {
            let owners = name.hasPrefix("claimOwners")
            let raw = name.dropFirst(owners ? "claimOwners".count : "claimWidget".count)
            let size = WidgetSize(rawValue: raw.lowercased()) ?? .standard
            let item = BoardItem(.claims)
            model.prefs.setStyle(owners ? .claimOwners : .standard, for: item)
            model.prefs.setSize(size, for: item)
            let width: CGFloat = size == .large || size == .wide ? 570 : 254
            return (AnyView(WidgetCard(module: item)), NSSize(width: width, height: size.height))
        }
        if name == "claimSetup" { return (AnyView(FileClaimEditor(dialog: FileClaimDialog(kind: .repository))), .zero) }
        guard let index = model.fileClaimIndexes.first, let worker = index.blocked.first?.slot.worker else { return nil }
        let kind: FileClaimDialog.Kind
        switch name {
        case "claimPlan": kind = .plan
        case "claimAccess": kind = .access
        case "claimHandoff": kind = .review(.handoff)
        default: return nil
        }
        let dialog = FileClaimDialog(kind: kind, board: index.board, worker: worker)
        return (AnyView(FileClaimEditor(dialog: dialog)), .zero)
    }
}
#endif
