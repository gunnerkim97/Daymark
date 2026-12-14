#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum BriefReviewFixture {
    static let caption = "강가에서 보낸 하루"
    static let credit = "Photo by Mina Park"
    static let promise = "We will send every print by Friday."
    static let title = "Portraits by the river"
    static let criteria = "Korean caption\nPhotographer credit\nLink to the collection"
    static let text = "\(caption).\n\(credit).\n\n\(promise)"

    static func create(_ service: BriefReviewService, long: Bool = false, additional: Bool = true) throws -> BriefReading {
        if additional {
            let labels = try BriefReview.expand("Location\nArtist\nLink", deliverables: "Seoul\nDaejeon\nIncheon\nBusan")
            let album = try BriefReview(title: long ? "지역별 전시의 정확한 위치와 사진가 이름이 소개된 출처 링크" : "Gallery guide",
                                       draft: .written("Seoul, Korea\nPhotographs by Mina Park"), requirements: labels)
            var first = try service.create(album)
            first = try service.revise(first, .link(labels[0].id, range: NSRange(location: 0, length: 12)))
            try service.revise(first, .link(labels[1].id, range: NSRange(location: 13, length: 24)))
            let one = try BriefReview(title: "Reading list", draft: .written("After the rain"),
                                      requirements: BriefReview.expand("Book title"))
            var only = try service.create(one)
            only = try service.revise(only, .link(one.requirements[0].id, range: NSRange(location: 0, length: 14)))
            try service.revise(only, .check(one.requirements[0].id, note: "Checked against the cover"))
        }
        let label = long ? "강가에서 보낸 하루를 담은 사진전의 작가와 인물 소개를 포함한 전시 안내문 원고 검토" : title
        let rows = try BriefReview.expand(long ? """
            전시 소개에 사용할 사진마다 자연스러운 한국어 설명과 촬영 당시의 분위기를 함께 적어 주세요.
            원본 사진의 사진가에게 등록된 영문 크레딧을 확인해 주세요.
            관람객이 전시의 나머지 사진을 이어서 볼 수 있도록 해당 작품을 바로 찾을 수 있는 링크를 넣어 주세요.
            """ : criteria)
        let brief = try BriefReview(title: label, draft: .written(text), requirements: rows)
        var item = try service.create(brief)
        for (i, phrase) in [caption, credit].enumerated() {
            item = try service.revise(item, .link(rows[i].id, range: (text as NSString).range(of: phrase)))
        }
        item = try service.revise(item, .check(rows[0].id, note: "Compared with the printed caption"))
        try service.checkpoint(item.review, name: "First proof")
        return item
    }

    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(BriefReview.self).isEmpty else { return }
        _ = try create(model.briefService, long: long)
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        guard let first = model.items(BriefReview.self).first(where: { $0.requirements.count == 3 }) else {
            model.showBrief()
            return
        }
        switch name {
        case "briefReviewDetail": model.showBrief(first.id)
        case "briefReviewReader": model.selectRequirement(first.requirements[1].id, in: first.id)
        case "briefReviewMissing": model.selectRequirement(first.requirements[2].id, in: first.id)
        case "briefReviewOutside": model.go(.briefReview, id: first.id, section: .briefOutside)
        case "briefReviewQueue": model.showBrief(filter: .awaiting)
        case "briefReviewAllMissing": model.showBrief(filter: .missing)
        case "briefReviewNamed":
            if let named = model.items(BriefReview.self).first(where: { $0.requirements.count > 3 }) {
                model.showBrief(named.id)
            }
        default: model.showBrief()
        }
    }

    static func pane(_ name: String, model: Workspace, width: CGFloat) -> (AnyView, NSSize)? {
        let desk = BriefDesk()
        if name == "briefReviewNew" {
            let view = BriefReviewEditor(reading: nil).environmentObject(desk).environment(\.narrowPage, width < 700)
            return (AnyView(view), .zero)
        }
        let sizes: [String: WidgetSize] = [
            "briefReviewGlance": .glance, "briefReviewStandard": .standard, "briefReviewWide": .wide,
            "briefReviewTall": .tall, "briefReviewLarge": .large, "briefReviewCompanion": .standard
        ]
        if let size = sizes[name] {
            let wide = size == .wide || size == .large
            let style = name == "briefReviewCompanion" ? DashboardStyle.briefChecks : .standard
            let content = WidgetBody(item: BoardItem(.briefReview), style: style, size: size)
                .frame(width: wide ? 530 : 234, height: size.bodyHeight).panel()
            return (AnyView(content), .zero)
        }
        guard let first = model.items(BriefReview.self).first(where: { $0.requirements.count == 3 }),
              let reading = model.briefReading(first.id) else { return nil }
        let action: BriefDesk.Form
        switch name {
        case "briefReviewEdit": action = .draft
        case "briefReviewVersions": action = .versions
        case "briefReviewShare": action = .sharing
        case "briefReviewCheck": action = .check(first.requirements[1].id)
        case "briefReviewQuestion": action = .question(first.requirements[2].id)
        default: return nil
        }
        let form = BriefReviewForm(item: .init(reading: reading, form: action))
            .environmentObject(desk).environment(\.narrowPage, width < 700)
        return (AnyView(form), .zero)
    }
}
#endif
