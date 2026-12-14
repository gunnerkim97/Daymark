#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum FigureFixture {
    static let title = "Postcards for the river exhibition"

    static func create(_ service: FigureService, long: Bool) throws -> FigureComparison {
        let earlier = Date(timeIntervalSince1970: 1_758_011_750)
        let one = try FigureComparison(title: long ? "서울과 대전의 설치 작업에 사용할 전시 안내문과 진열대의 세부 치수" : "Exhibition shelving",
                                       original: "상단 5 m\n하단 3 m", draft: "Top 300 cm\nBottom 500 cm", now: earlier)
        let two = try FigureComparison(title: "Binder samples", original: "초판 3부", draft: "Order 3 copies",
                                       now: earlier.addingTimeInterval(-10))
        let name = long ? "초판과 재판의 엽서 인쇄 부수를 확인하는 서울 강변전시 기획팀의 해외 배포용 주문서" : title
        let label = long ? "열두 명의 작가가 함께 준비한 한강 사진전의 첫 번째 인쇄에 포함된 수량은 초판" : "초판"
        let phrase = long ? "First printing for the riverside exhibition presented jointly by twelve artists" : "First printing"
        let first = try FigureComparison(title: name,
            original: "\(label) 2만 5천 부\n재판 3,000부\n선반 너비 80 cm\n발송 3~5일\n추가 주문 400부",
            draft: "\(phrase) 2,500 copies\nReprint 3,000 copies\nShelf width 800 mm\nDelivery 3–5 days")
        var value = try first.approve(.copies, enabled: true)
        value = try value.check(value.rows[1].id)
        try service.save(one, replacing: nil)
        try service.save(two, replacing: nil)
        try service.save(value, replacing: nil)
        return value
    }

    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(FigureReview.self).isEmpty else { return }
        _ = try create(model.figureService, long: long)
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        guard let first = model.items(FigureReview.self).first(where: { !$0.approvals.isEmpty }),
              let value = try? FigureComparison(first) else { model.openFigures(); return }
        switch name {
        case "figuresDetail": model.openFigures(first.id)
        case "figuresQueue": model.openFigures(filter: .pending)
        case "figuresReader": model.openFigure(value.rows[0], in: value)
        case "figuresMissing": model.openFigure(value.rows.last!, in: value)
        case "figuresUnmatched": model.openFigures(first.id, filter: .unmatched)
        case "figuresManual":
            if let row = value.rows(in: .manual).first { model.openFigure(row, in: value) }
        case "figuresApproval", "figuresSwap":
            let asking = name == "figuresApproval"
            if let item = model.items(FigureReview.self).first(where: { $0.approvals.isEmpty && ($0.title == "Binder samples") == asking }),
               let alternate = try? FigureComparison(item) {
                model.openFigure(alternate.rows[0], in: alternate)
            }
        default: model.openFigures()
        }
    }

    static func pane(_ name: String, model: Workspace, width: CGFloat) -> (AnyView, NSSize)? {
        let sizes: [String: WidgetSize] = [
            "figuresGlance": .glance, "figuresStandard": .standard, "figuresWide": .wide,
            "figuresTall": .tall, "figuresLarge": .large, "figuresCompanion": .standard
        ]
        if let size = sizes[name] {
            let wide = size == .wide || size == .large
            let style = name == "figuresCompanion" ? DashboardStyle.figureQueue : .standard
            let content = WidgetBody(item: BoardItem(.figures), style: style, size: size)
                .frame(width: wide ? 530 : 234, height: size.bodyHeight).panel()
            return (AnyView(content), .zero)
        }
        let first = model.items(FigureReview.self).first(where: { !$0.approvals.isEmpty })
        let value = first.flatMap { try? FigureComparison($0) }
        let action: FigureDesk.Form
        switch name {
        case "figuresNew": action = .sample
        case "figuresGuide": action = .guide
        case "figuresUnits": action = .units
        case "figuresReuse": action = .duplicate
        case "figuresPair", "figuresCorrect", "figuresVerify":
            guard let row = value?.rows.first else { return nil }
            action = name == "figuresPair" ? .pair(row.id) : (name == "figuresCorrect" ? .correct(row.id) : .verify(row.id))
        default: return nil
        }
        let form = FigureForm(item: .init(form: action, comparison: value))
            .environmentObject(model.figureDesk).environment(\.narrowPage, width < 700)
        return (AnyView(form), .zero)
    }
}
#endif
