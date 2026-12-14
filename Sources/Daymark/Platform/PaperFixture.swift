#if DEBUG
import Foundation
import DaymarkCore

extension RenderFixtures {
    static func writePaperExamples(model: Workspace, to output: URL) throws {
        guard model.isPreview else { throw DaymarkError("Paper samples require a disposable database.") }
        let date = model.now
        let day = BriefPlan(day: date)
        var intent = day
        intent.intention = "Send a proof that tells the story in eight photographs."
        var work: [WorkItem] = []
        let titles = ["Review the riverside interview", "Sketch the first spread", "Check names with the editor",
                      "강변 산책과 다음 주 전시 준비", "Pick up paper samples", "Choose a cover photograph",
                      "Send the proof to Mina", "Write captions for the opening sequence"]
        for (index, title) in titles.enumerated() {
            var item = WorkItem(title: title)
            item.duration = [45, 90, 15, 40, 25, 20, 10, 45][index]
            if index != 7 { item.day = date }
            if index < 4 { item.minute = [510, 630, 810, 980][index] }
            if [2, 6, 7].contains(index) { item.deadline = date }
            if index == 4 { item.completedAt = date }
            item.notes = "PRIVATE WORK NOTES"
            work.append(item)
        }
        intent.taskIDs = [work[2].id, work[1].id, work[6].id]
        var options = PaperPlan.Options()
        options.completed = true
        let sample = PaperPlan(first: date, count: 1, tasks: work, plans: [intent], options: options)
        let daily = try PaperDocument(plan: sample, style: .init())
        try daily.bytes.write(to: output.appendingPathComponent("planner.pdf"))
        let dense = (0..<44).map { i -> WorkItem in
            var item = work[i % work.count]
            item.id = UUID()
            item.title = "\(i + 1)  " + String(repeating: "다음 주 녹음 인터뷰 확인 및 스튜디오 사진 인쇄용 표지와 영어 제목 교차 확인 ", count: 4)
            return item
        }
        intent.intention = String(String(repeating: "오늘 목표에 집중하고 인터뷰를 검토하기 ", count: 20).prefix(240))
        intent.taskIDs = Array(dense.prefix(3)).map(\.id)
        let batch = PaperPlan(first: date, count: 2, tasks: dense, plans: [intent], options: options)
        let full = try PaperDocument(plan: batch, style: .init(stock: .letter, grayscale: true, grid: true))
        try full.bytes.write(to: output.appendingPathComponent("overflow.pdf"))
    }
}
#endif
