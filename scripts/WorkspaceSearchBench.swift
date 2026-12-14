import Foundation
import DaymarkCore

/// The command palette uses the asynchronous matcher. This fixture measures
/// ranking, matching and excerpt creation after Swift records are available.
enum WorkspaceSearchBench {
    static func run(_ count: Int) async {
        let projects = (0..<24).map { Project(name: "Journal \($0)") }
        var tasks = [WorkItem](), notes = [Note](), runs = [AgentRun]()
        let english = String(repeating: "Discuss image quality with editor. Need a few copies for testing. ", count: 15)
        let korean = String(repeating: "편집자와 원고 검토. 시험 인쇄 일정은 다음 주까지. ", count: 15)
        for i in 0..<count {
            let ko = i % 5 == 2
            var task = WorkItem(title: ko ? "전시 준비를 위한 사진 출력 \(i)" : "Prepare images for spring fair \(i)")
            if i % 4 == 0 { task.notes = ko ? "표지 선택 및 계절 확인" : "Check paper sizes with vendor" }
            task.projectID = projects[i % projects.count].id
            task.tags = ko ? ["사진", "전시\(i % 12)"] : ["exhibit", "test\(i % 12)"]
            if i % 7 == 0 { task.steps = [Step(title: "진행 상태 확인"), Step(title: "Compare with prior run")] }
            if i % 2 == 0 { task.completedAt = Date() }
            tasks.append(task)
            if i % 2 == 0 {
                var note = Note(title: ko ? "컬러 선택 \(i)" : "Exhibition colors \(i)", body: (ko ? korean : english) + " \(i)")
                note.tags = task.tags
                notes.append(note)
            }
            if i % 10 == 0 {
                var run = AgentRun(title: "Check exhibition selection \(i)", agent: "Proofreader", provider: .omlx, model: "local")
                run.summary = "Checked the editorial comments on deliverable \(i)."
                run.output = "Private material"
                runs.append(run)
            }
        }
        let search = WorkspaceSearch(tasks: tasks, notes: notes, projects: projects, runs: runs)
        print("Search fixture: \(tasks.count) tasks, \(notes.count) notes, \(runs.count) runs, \(projects.count) projects.")
        print("Interactive matcher, in memory. Median of five searches, milliseconds.")
        for term in ["prepare", "neverfound", "copies", "사진", "#사", "editor #test1", "Deliverable"] {
            let expected = search.matches(term)
            var times = [Double]()
            for _ in 0..<5 {
                let start = DispatchTime.now().uptimeNanoseconds
                let actual = await search.matching(term)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) * 1e-6)
                precondition(actual == expected)
            }
            print("\(term)\t\(String(format: "%.2f", times.sorted()[2]))\t\(expected.count) results")
        }
    }
}
