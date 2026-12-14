#if DEBUG
import AppKit
import SwiftUI
import PDFKit
import DaymarkCore
import UniformTypeIdentifiers

@MainActor enum PaperReturnFixture {
    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.paperPages.isEmpty else { return }
        let names = long ? [
            "미술관 정문을 이용하기 어려운 관람객을 위해 전시실로 가는 안내 표지판의 위치와 방향을 최종 확인하기",
            "관람객 안내 데스크에 비치할 새 점자 자료와 영어 안내문을 인쇄소에서 수령하기",
            "서쪽 전시실 오른쪽 소화전 앞에 설치된 모형의 안전선과 관람 동선 검토",
            "지하철 출구부터 전시장까지 도보 이동 시간을 정리하고 자원봉사자에게 공유할 길 안내문 작성하기",
            String(repeating: "표지 위치와 안내문을 꼼꼼하게 확인해 주세요. ", count: 7)
        ] : [
            "Check the signs at the east entrance", "Collect the visitor maps",
            "Compare the wall labels against the proof", "Walk the accessible route",
            "Leave large-print guides at the front desk"
        ]
        let now = Date()
        for index in 0..<4 {
            let day = Planner().addingDays(-index, to: now)
            let created = now.addingTimeInterval(Double(-index * 86_400 - 3600))
            var tasks = [WorkItem]()
            for (slot, name) in names.enumerated() {
                var row = WorkItem(title: index == 0 ? name : "Tour \(index) — " + name)
                row.createdAt = created.addingTimeInterval(-3_600)
                row.day = day
                row.notes = "PRIVATE_NOTE"
                if slot == 0 && index == 0 {
                    row.deadline = day
                    row.minute = 540
                    try row.setRecurrence(.weekly)
                }
                try model.db.storeTask(row)
                tasks.append(row)
            }
            let proof = try model.paperService.proof(day: day, stock: index == 2 ? .letter : .a4,
                                                     tasks: tasks, now: created)
            let review = try model.paperService.keep(proof)
            if index == 1 || index == 3 {
                let image = try PaperReturnMarking.marked(proof).read()
                let ids = Set(tasks.prefix(index == 1 ? 2 : 1).map(\.id))
                let plan = try model.paperService.plan(review, scan: image, selected: ids,
                                                       completed: created.addingTimeInterval(1500))
                try model.paperService.apply(plan, approved: true, now: created.addingTimeInterval(1800))
                if index == 3 {
                    let latest = try model.paperService.review(review.page.id)
                    try model.paperService.setClosed(true, on: latest)
                }
            }
        }
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        let pages = model.paperPages
        if name == "paperReturnDetail", let page = pages.first {
            model.openPaper(page.id)
        } else if name == "paperReturnHistory", let page = pages.first(where: { !$0.batches.isEmpty }) {
            model.openPaper(page.id, batch: page.batches.first?.id)
        } else {
            model.go(.paperReturn)
        }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        switch name {
        case "paperReturnChooser":
            return (AnyView(PaperReturnComposer(day: Date())), .zero)
        case "paperReturnShare":
            return (AnyView(PaperReturnSharing()), .zero)
        case "paperReturnStandard", "paperReturnTall", "paperReturnLarge", "paperReturnWide", "paperReturnGlance":
            let size: WidgetSize = switch name {
            case "paperReturnGlance": .glance
            case "paperReturnWide": .wide
            case "paperReturnLarge": .large
            case "paperReturnTall": .tall
            default: .standard
            }
            let width: CGFloat = size == .wide || size == .large ? 530 : 234
            return (AnyView(WidgetBody(item: BoardItem(.paperReturn), style: .standard, size: size)
                .frame(width: width).padding(18).background(.paper)), .zero)
        case "paperReturnPreview", "paperReturnReview", "paperReturnConfirm", "paperReturnAlign":
            guard let id = model.paperPages.first?.id, let review = try? model.paperService.review(id),
                  let proof = review.printable else { return nil }
            if name == "paperReturnPreview" { return (AnyView(PaperReturnComposer(proof: proof)), .zero) }
            guard let raster = try? PaperReturnMarking.marked(proof), let scan = try? raster.read() else { return nil }
            let session = name == "paperReturnAlign" ?
                PaperReturnSession(align: raster, review: review, model: model) :
                PaperReturnSession(preview: scan, review: review, model: model)
            if name == "paperReturnConfirm" {
                for row in review.rows.prefix(2) { session.toggle(row) }
                session.preview()
            }
            return (AnyView(PaperReturnContent(session: session)), .zero)
        default: return nil
        }
    }
}
#endif
