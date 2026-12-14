#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

@MainActor
enum ReferenceFixture {
    static func records(extended: Bool = false) -> [Note] {
        let title = extended ? "다음 주 녹음 인터뷰의 촬영 장소와 구성, 색상 및 인쇄용 최종 표지 점검과 인터뷰 승인" : "Proof notes"
        var source = Note(title: extended ? "다음 호의 인쇄 전 점검 사항 및 기획 회의 결론과 다음 주 작업 요청" : "First edition checklist", body: """
        ## Before printing
        Check the paper weight against [[\(title)]] before sending.
        Confirm the count with [[Bookshop orders]].
        Revisit [[\(title)]] in daylight.
        Send [[Press schedule]] to the shop.
        """)
        source.id = UUID(uuidString: "5AA62762-767A-46DD-819C-90FF7249EBCB")!
        var paper = Note(title: title, body: "Check the cloud detail on the warm uncoated sheet.")
        paper.id = UUID(uuidString: "DE4312AE-8EA3-4488-864D-D50CDC17912B")!
        paper.origin = extended ? "대화 기록에서 가져온 오랜 인쇄 샘플 및 확인 사항" : "Meeting"
        paper.tags = [extended ? "긴 프로젝트 이름과 인터뷰의 촬영 장소" : "Print"]
        var text = Note(title: title, body: "Use the shorter caption under the first interview.")
        text.id = UUID(uuidString: "41F347BB-7934-4F35-B5EF-F8EB34ABD204")!
        text.tags = ["Copy"]
        text.updatedAt = Date(timeIntervalSinceNow: -300000)
        var order = Note(title: "Bookshop orders", body: "Keep ten copies for the opening night.")
        order.id = UUID(uuidString: "2D310FB2-2FAB-45A8-B314-28C9E798035F")!
        var separate = Note(title: "Press handoff", body: "Review [[Cover credits]] before sending the proof.")
        separate.id = UUID(uuidString: "FFB909BE-B7A0-4DCB-8680-996C09CA36BD")!
        separate.updatedAt = Date(timeIntervalSinceNow: -400000)
        return [source, paper, text, order, separate]
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        let env = ProcessInfo.processInfo.environment
        let notes = env["DAYMARK_EMPTY"] == "1" ? [] : records(extended: env["DAYMARK_LONG"] == "1")
        let audit = ReferenceAudit(notes: notes)
        let local: Workspace
        do {
            let db = try Database(url: model.db.url.deletingLastPathComponent().appendingPathComponent("reference-fixture.sqlite"))
            for note in notes { try db.save(note) }
            local = Workspace(database: db)
        } catch { return nil }
        let focused = name == "linkReview" ? nil : audit.entries.first
        var proposed: ReferenceChange?
        if name == "linkPreview", let first = focused {
            proposed = try? audit.preview(source: first.id.noteID, title: first.text, target: notes[1].id)
        }
        let view = ReferenceDesk(initial: audit, focus: focused?.id, review: proposed) { _ in }
        return (AnyView(view.environmentObject(local)), .zero)
    }
}
#endif
