#if DEBUG
import DaymarkCore
import SwiftUI

/// Small synthetic inputs for the offscreen renderer. None of these are
/// installed as starters in an ordinary workspace.
@MainActor
enum WorkshopFixture {
    static func install(_ model: Workspace, long: Bool = false) throws {
        guard model.isPreview else { throw DaymarkError("Expected a disposable Workshop database.") }
        let db = model.db
        let service = WorkshopService(database: db)
        let suffix = long ? "  인쇄와 편집 작업을 위한 아주 긴 판형 점검 및 전시 준비 프로젝트" : ""
        var press = Project(name: "Print production" + suffix)
        press.tint = "teal"
        var launch = Project(name: "Book launch" + suffix)
        launch.tint = "purple"
        try db.save(press)
        try db.save(launch)

        var shipped = Note(title: "Studio setup" + suffix, body: """
            - [ ] Reserve the proofing table\(suffix)
            - [ ] Clean the press\(suffix)
            - [ ] Pick up two ink samples\(suffix)
            """)
        shipped.tags = ["studio"]
        try db.save(shipped)
        var quick = WorkshopStarter.checklist.recipe
        quick.tag = "studio"
        quick.fallback.projectID = press.id
        try service.save(quick)
        let prepared = try service.preview(quick)
        _ = try service.apply(prepared, approving: Set(prepared.review().selected.map(\.id)))

        var inbox = Note(title: "Production notebook" + suffix, body: """
            - [ ] Pack the sample copies\(suffix)
            - [x] Return spare stock
            TODO: Check the loading entrance
            """)
        inbox.tags = ["edition"]
        try db.save(inbox)
        var publicity = Note(title: "Launch checklist" + suffix, body: """
            - [ ] Send invitations\(suffix)
            - [ ] Confirm the venue
            """)
        publicity.tags = ["edition", "launch"]
        try db.save(publicity)
        try db.storeTask(WorkItem(title: "Confirm the venue"))
        var meeting = MeetingDraft(day: model.now)
        meeting.title = "Cover proof review" + suffix
        meeting.tags = ["edition", "press"]
        meeting.meeting.actions = [
            MeetingAction(title: "Check ink density" + suffix, owner: "유진", deadline: Planner().addingDays(2, to: model.now)),
            MeetingAction(title: "Ask for a warmer paper sample" + suffix, owner: "Hana")
        ]
        _ = try MeetingService(database: db).save(meeting)
        try service.save(WorkshopStarter.meetings.recipe)
        var filter = WorkshopRecipe(name: "First edition handoff" + suffix)
        filter.tag = "edition"
        filter.branches = [
            .init(tag: "press", destination: .init(projectID: press.id, minutes: 25, priority: 3)),
            .init(tag: "launch", destination: .init(projectID: launch.id, minutes: 15, priority: 1))
        ]
        try service.save(filter)
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        let id = model.items(WorkshopRecipe.self).first?.id
        switch name {
        case "workshopNotes": model.go(.workshop, id: id, section: .workshopStep(.notes))
        case "workshopActions": model.go(.workshop, id: id, section: .workshopStep(.actions))
        case "workshopRoutes": model.go(.workshop, id: id, section: .workshopStep(.route))
        case "workshopReview": model.go(.workshop, id: id, section: .workshopStep(.review))
        case "workshopHistory": model.go(.workshop, section: .workshopHistory)
        case "workshopWidgets", "workshopGlance", "workshopTall", "workshopLarge", "workshopWide":
            let size: WidgetSize = switch name {
            case "workshopGlance": .glance
            case "workshopTall": .tall
            case "workshopLarge": .large
            case "workshopWide": .wide
            default: .standard
            }
            var layout = DashboardLayout(name: "Workshop", widgets: [.workshop], wide: [],
                                         sizes: [.workshop: size]).applying(to: model.prefs)
            if size.rows < 4 {
                layout.setCompanion(for: .workshop, visible: true)
                layout.setSize(size, for: BoardItem(companionFor: .workshop))
            }
            model.prefs = layout
            model.go(.dashboard)
        default: model.go(.workshop)
        }
    }
}
#endif
