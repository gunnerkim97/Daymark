#if DEBUG
import DaymarkCore
import SwiftUI

@MainActor
enum PrivateDraftFixture {
    static func install(_ name: String, model: Workspace, long: Bool) throws {
        guard model.isPreview else { return }
        let state = model.privateDraft
        state.clear()
        if name == "draftCompose" { return }
        if name == "draftExample" || name == "draftExampleChoices" {
            state.tryExample()
            state.preview()
            state.checkedMessage = true
            state.proceed(in: model)
            state.showValues = true
            state.showChanges = name == "draftExampleChoices"
            return
        }
        let source = long ? """
        윤지수 님,

        성수동에서 진행하는 겨울 전시 ‘빛과 그림자 사이에 있는 강의 풍경’과 관련한 이번 계약의 검토 의견을 부탁드립니다.
        \(String(repeating: "기한과 일정에 문제가 있는지도 확인 부탁드립니다. ", count: 10))
        보내실 곳은 archive@example.org 입니다.
        """ : """
        Hi Clara,

        Please send the estimates for the river exhibition to Junho by Thursday.
        The print shop offered ₩680,000 for the first run of 120 books.

        Can you confirm the date with me before you approve the proof?

        Thanks,
        Maya
        """
        state.text = source
        state.start()
        let protect = long ? ["윤지수", "성수동", "빛과 그림자 사이에 있는 강의 풍경", "archive@example.org"]
                           : ["Clara", "Junho", "Thursday", "₩680,000", "Maya"]
        for item in protect { state.protect((source as NSString).range(of: item)) }
        if name == "drafts" { return }
        if name == "draftSend" {
            let profile = AgentProfile(name: long ? String(repeating: "아주 긴 로컬 연결 이름 ", count: 4) : "Studio Mac",
                                       provider: .omlx, model: long ? String(repeating: "long-name-", count: 12) : "local-writer")
            try model.db.save(profile)
            model.reload()
            state.preview(destination: profile)
            return
        }
        state.preview()
        if name == "draftPreview" { return }
        guard let exchange = state.exchange else { throw DaymarkError("Expected a masked preview.") }
        let reply = exchange.block.replacingOccurrences(of: "Please send", with: "Could you please send")
            .replacingOccurrences(of: " by ", with: " after ")
            .replacingOccurrences(of: ".\nThe print shop", with: "?\nThe print shop")
            .replacingOccurrences(of: "Can you confirm the date with me", with: "I’d appreciate it if you could confirm the date with me")
            .replacingOccurrences(of: "proof?", with: "proof.")
            .replacingOccurrences(of: "Thanks,", with: "Thanks for your help,")
            .replacingOccurrences(of: "보내실 곳은", with: "회신하실 곳은")
        if name == "draftError" { state.fixtureReply(reply.replacingOccurrences(of: exchange.tokens[0], with: ""), in: model) }
        else { state.fixtureReply(reply, in: model) }
        state.showValues = name == "draftReview" || name == "draftChanges"
        state.showChanges = name == "draftChanges"
    }

    static func pane(_ name: String) -> (AnyView, NSSize) {
        let width: CGFloat = name == "draftMini" ? 270 : name == "draftWide" ? 602 : 308
        return (AnyView(WidgetCard(module: BoardItem(.drafts))), NSSize(width: width, height: 270))
    }
}
#endif
