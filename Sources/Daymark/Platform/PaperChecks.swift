#if DEBUG
import AppKit
import SwiftUI
import PDFKit
import DaymarkCore

extension InteractionChecks {
    func paperChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected a hidden fixture.") }
        let day = model.now
        var task = WorkItem(title: "Return the prints")
        task.notes = "PRIVATE NOTES"
        task.day = day
        task.minute = 540
        var plan = BriefPlan(day: day)
        plan.intention = "Deliver a photograph"
        plan.taskIDs = [task.id]
        var settings = PaperPlan.Options()
        let agenda = PaperPlan(first: day, count: 7, tasks: [task], plans: [plan])
        let report = try PaperDocument(plan: agenda, style: .init())
        guard let pdf = PDFDocument(data: report.bytes), let content = pdf.page(at: 0)?.string else {
            throw DaymarkError("Unreadable daily plan.")
        }
        try expect(pdf.pageCount == 7 && content.contains(task.title) && content.contains(plan.intention),
                   "A week starts with the chosen daily briefing")
        try expect(content.contains("09:00") && !content.contains(task.notes), "Planned time prints without task notes")
        settings.hideTitles = true
        let hidden = try PaperDocument(plan: PaperPlan(first: day, count: 1, tasks: [task], plans: [plan], options: settings),
                                       style: .init(stock: .letter, grayscale: true))
        let privateText = PDFDocument(data: hidden.bytes)?.string ?? ""
        try expect(privateText.contains("09:00") && !privateText.contains(task.title) && !privateText.contains(plan.intention),
                   "The anonymous schedule removes the title and intention from the PDF itself")
        var batch = [WorkItem]()
        for index in 0..<35 {
            var work = WorkItem(title: String(format: "Plan %03d", index))
            work.day = day
            batch.append(work)
        }
        let dense = try PaperDocument(plan: PaperPlan(first: day, count: 1, tasks: batch, plans: []), style: .init())
        let full = PDFDocument(data: dense.bytes)?.string ?? ""
        try expect(dense.pages.count == 3 && batch.allSatisfy({ full.contains($0.title) }),
                   "Busy days continue onto additional pages without losing tasks")
        try expect(dense.preview(1, scale: 0.5) != nil && dense.preview(3, scale: 0.5) == nil,
                   "Preview renders a real page and refuses an invalid index")
        let prior = try model.db.all(WorkItem.self)
        let host = NSHostingView(rootView: PaperPlanSheet(day: day).environmentObject(model))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        defer { panel.orderOut(nil) }
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.workspace = model
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        try await Task.sleep(for: .milliseconds(490))
        try await click(panel, x: 159, y: panel.frame.height - 96)
        try await click(panel, x: 25, y: panel.frame.height - 289)
        try await click(panel, x: 423, y: panel.frame.height - 427)
        try await click(panel, x: 463, y: panel.frame.height - 428)
        try expect(try model.db.all(WorkItem.self) == prior, "Changing date range, privacy and preview leaves the schedule intact")
    }
}
#endif
