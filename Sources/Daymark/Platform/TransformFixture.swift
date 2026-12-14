#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum TransformFixture {
    static let rows = """
    Ticket,Name,Pickup,Studio
    007,Hana,007,Bookbinding
    014,민서,028,Printmaking
    000,🧑🏽‍🎨,901,Letterpress
    103,Carina,090,Drawing
    104,Ren,,Printmaking
    105,June,008,Bookbinding
    106,Sam,045,Drawing
    107,June,008,Bookbinding
    108,+7,101,Printmaking
    """

    static let pattern = TransformPattern([.init("Name"), .init("Pickup", before: " / ")])

    static func install(_ model: Workspace, long: Bool = false) throws {
        guard model.isPreview else { throw DaymarkError("Expected an isolated transform fixture.") }
        let suffix = long ? "  초판 제작과 공연장 및 인쇄 작업장의 새 회원 명찰 출력용 서식" : ""
        let rules = [
            TransformRule(name: "Workshop pickup" + suffix, pattern: pattern),
            TransformRule(name: "Mailing list" + suffix, pattern: TransformPattern([
                .init("Name", part: .lastWord), .init("Name", part: .firstWord, before: ", ")
            ])),
            TransformRule(name: "Press contacts" + suffix, pattern: TransformPattern([
                .init("Email", part: .domain), .init("Department", before: "  /  ")
            ])),
            TransformRule(name: "Proof filenames" + suffix, pattern: TransformPattern([
                .init("Project", part: .initials), .init("Edition", before: "-"), .init("Page", before: "_")
            ]))
        ]
        for rule in rules.reversed() { try model.db.save(rule) }
        model.reload()
    }

    static func prepare(_ name: String, model: Workspace, long: Bool) async throws {
        guard model.isPreview else { return }
        let workspace = model.transformSession
        let sample = try TransformInput.sampleRows()
        let title = long ? "워크숍 참가 명단과 담당자의 접수 번호를 확인하는 참가증 인쇄용 데이터" : "Workshop tickets"
        let example = TransformInput(source: sample.source, title: title)
        switch name {
        case "transforms": workspace.sample()
        case "transformColumns", "transformIdentical":
            let prefix = (1...32).map { "Field\($0)" }.joined(separator: ",")
            let padding = String(repeating: "other,", count: 32)
            let second = name == "transformColumns" ? "028" : "014"
            let text = """
            \(prefix),Ticket,Name,Pickup
            \(padding)007,Hana,007
            \(padding)014,민서,\(second)
            """
            workspace.load(TransformInput(source: try TableSource(data: Data(text.utf8)), title: title))
            workspace.example = "Hana / 007"
            workspace.learn()
        case "transformInput":
            workspace.load(example)
            workspace.example = "Hana / 007"
        case "transformIntro": workspace.clear()
        case "transformResults", "transformBuilder":
            workspace.load(example, applying: pattern)
        case "transformWarning", "transformCorrection", "transformJSON", "transformTasks":
            let raw = try TableSource(data: Data(rows.utf8))
            workspace.load(TransformInput(source: raw, title: title), applying: pattern)
        default: return
        }
        for _ in 0..<100 {
            if !workspace.working { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        if let error = workspace.error { throw DaymarkError(error) }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        let session = model.transformSession
        let rule = model.items(TransformRule.self).first
        switch name {
        case "transformCard", "transformMini", "transformWide":
            let width: CGFloat = name == "transformMini" ? 256 : name == "transformWide" ? 648 : 301
            return (AnyView(WidgetCard(module: BoardItem(.transforms))), NSSize(width: width, height: 270))
        case "transformBuilder":
            guard let source = session.input?.source else { return nil }
            return (AnyView(TransformComposer(session: session, source: source)), .zero)
        case "transformCorrection":
            guard let source = session.input?.source, let row = session.report?.rows.first(where: { $0.caution != nil }) else { return nil }
            return (AnyView(TransformCorrection(session: session, source: source, item: row, pattern: pattern)), .zero)
        case "transformTasks":
            guard let report = session.report else { return nil }
            return (AnyView(TransformTasks(request: TransformTaskRequest(rows: report.rows, total: report.rows.count))), .zero)
        case "transformJSON":
            guard let report = session.report else { return nil }
            return (AnyView(TransformExport(result: report)), .zero)
        case "transformUse":
            return (AnyView(TransformInputSheet(TransformRequest(rule: rule))), .zero)
        case "transformReview":
            return (AnyView(TransformInputSheet(TransformRequest(rule: rule, selection: rows))), .zero)
        case "transformMap":
            let edited = rows.replacingOccurrences(of: "Pickup", with: "Locker")
            return (AnyView(TransformInputSheet(TransformRequest(rule: rule, selection: edited))), .zero)
        case "transformPaste":
            return (AnyView(TransformInputSheet(TransformRequest())), .zero)
        case "transformShare":
            guard let rule else { return nil }
            return (AnyView(TransformSharing(rule: rule)), .zero)
        case "transformName":
            return (AnyView(TransformNaming(pattern: pattern)), .zero)
        default: return nil
        }
    }
}
#endif
