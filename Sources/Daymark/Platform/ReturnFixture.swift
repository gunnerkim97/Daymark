#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum ReturnFixture {
    static func request(day: Date, long: Bool = false, number: Int = 0) -> ReturnRequest {
        let print = long
            ? ("Prepare the second color proof for the museum’s winter exhibition catalogue",
               "Check the registration and color accuracy of the cover before sending the catalogue to the printer")
            : ("Start color proof", "Check the print run")
        let headings = [("Start render", "Check result"), print,
                        ("Prepare the review copy", "Collect the finished pages")]
        let titles = long && number == 0 ?
            ("미술관의 야간 전시에서 공개할 한강의 사계절 다큐멘터리 영상 렌더링 시작",
             "한강의 사계절 다큐멘터리 영상과 전시 해설 오디오가 정확하게 일치하는지 확인") :
            headings[number % headings.count]
        return .init(launch: .create(id: UUID(), title: titles.0, minutes: 15),
                     check: .create(id: UUID(), title: titles.1, minutes: 15),
                     day: day, earliest: 540, processMinutes: 75, graceMinutes: 30)
    }

    static func addMeeting(_ db: Database, day: Date) throws {
        var meeting = WorkItem(title: "Studio meeting")
        meeting.day = day
        meeting.minute = 630
        meeting.duration = 45
        try db.storeTask(meeting)
    }

    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(ReturnWindow.self).isEmpty else { return }
        let service = ReturnService(model.db)
        let planner = Planner()
        for index in 0...2 {
            let day = planner.addingDays(25 + index, to: model.now)
            if index == 0 { try addMeeting(model.db, day: day) }
            let draft = request(day: day, long: long, number: index)
            let context = model.returnContext(on: day)
            if let pair = try service.options(draft, context: context).recommended {
                let reviewed = try service.review(draft, pair: pair, context: context)
                try service.reserve(reviewed, context: context)
            }
        }
        try addMeeting(model.db, day: planner.addingDays(28, to: model.now))
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        switch name {
        case "returnDetail": model.openNextReturn()
        case "returnExample": model.go(.returnWindows, section: .returnExample)
        case "returnNew": model.go(.returnWindows, section: .returnNew)
        default: model.go(.returnWindows)
        }
    }

    static func pane(_ name: String, model: Workspace, width: CGFloat, height: CGFloat) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name == "returnSettings" {
            return (AnyView(ModulePreview(module: .returnWindows).frame(width: 270, height: 102).padding(18)), .zero)
        }
        let item = BoardItem(.returnWindows)
        if name == "returnCards" {
            let view = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .glance).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .returnQueue, size: .glance).frame(width: 234).panel(padding: 12)
                }
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .standard).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .returnQueue, size: .standard).frame(width: 234).panel(padding: 12)
                }
                WidgetBody(item: item, style: .standard, size: .wide).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(view), .zero)
        }
        if name == "returnLarge" {
            let view = HStack(spacing: 14) {
                WidgetBody(item: item, style: .standard, size: .tall).frame(width: 234).panel()
                WidgetBody(item: item, style: .returnQueue, size: .large).frame(width: 530).panel()
            }.padding(14)
            return (AnyView(view), .zero)
        }
        if name == "returnChoices" || name == "returnApproval" {
            let day = Planner().addingDays(28, to: model.now)
            let long = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
            let draft = request(day: day, long: long)
            let service = ReturnService(model.db)
            let context = model.returnContext(on: day)
            guard let options = try? service.options(draft, context: context) else { return nil }
            if name == "returnApproval", let option = options.recommended,
               let review = try? service.review(draft, pair: option, context: context) {
                return (AnyView(ReturnApproval(review: review)), .zero)
            }
            let view = ReturnChoices(options: options, edit: {})
                .environment(\.narrowPage, width < 750).padding(18)
            return (AnyView(view), .init(width: min(width, 932), height: height))
        }
        return nil
    }
}
#endif
