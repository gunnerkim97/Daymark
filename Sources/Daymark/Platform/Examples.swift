import SwiftUI
import DaymarkCore

struct ExamplePack: Record {
    static let kind = "examples"
    var id = UUID()
    var projectIDs = [UUID]()
    var tasks = [UUID]()
    var notes = [UUID]()
    var sessions = [UUID]()
    var questionID: UUID?

    static func add(to db: Database, full: Bool = false) throws {
        try db.transaction {
            if try !db.all(ExamplePack.self).isEmpty { return }
            let planner = Planner()
            let now = Date()
            var pack = ExamplePack()
            var project = Project(name: "Field journal")
            project.details = "A short photo essay about the river and the people who use it."
            project.tint = "teal"
            var studio = Project(name: "Studio")
            studio.tint = "purple"
            var home = Project(name: "Personal")
            home.tint = "orange"
            let groups = full ? [project,studio,home] : [project]
            for p in groups { try db.save(p); pack.projectIDs.append(p.id) }
            let examples = [
                ("Choose the cover photo",0,0,540,30),
                ("Edit the riverside interview",0,0,610,50),
                ("Sketch the opening spread",1,0,810,45),
                ("Walk the north bank",2,0,1020,40),
                ("Send a proof to Mina",0,0,-1,15),
                ("Review the print estimate",1,1,630,15),
                ("Pick up contact sheets",2,2,900,25),
                ("Collect captions for the archive",0,-1,-1,30)
            ]
            for (i, entry) in examples.enumerated() {
                var item = WorkItem(title: entry.0)
                item.projectID = groups[entry.1 % groups.count].id
                item.day = entry.2 < 0 ? nil : planner.addingDays(entry.2, to: now)
                item.minute = entry.3 < 0 ? nil : entry.3
                item.duration = entry.4
                if i == 0 { item.completedAt = now }
                if i == 1 {
                    item.steps = ["Check the transcript","Choose two quotes","Confirm the spelling of names"].map { Step(title: $0) }
                    item.steps[0].isDone = true; item.priority = 2
                    item.tags = ["writing"]
                }
                if i == 2 { item.deadline = planner.addingDays(2, to: now) }
                try db.save(item)
                pack.tasks.append(item.id)
            }
            let proof = RoadmapMilestone(title: "Proof ready", day: planner.addingDays(2, to: now), taskID: pack.tasks[4])
            try RoadmapService(database: db).save(proof, in: project)
            var notes = [
                Note(title: "North bank walk", body: "Meet at the station exit just before sunset. Bring the 35 mm lens and a spare battery."),
                Note(title: "Paper and binding", body: "Try a warm uncoated stock. Compare how the blue shadows in the cover photo print on each sample."),
                Note(title: "Interview highlights", body: "The ferry crossing is the common thread. Follow it from the first departure to the last ride home."),
                Note(title: "Field journal outline", body: "Open on the river at dawn. See [[Interview highlights]] for the middle section. Close with portraits from the [[North bank walk]].")
            ]
            notes[3].links = Array(notes.prefix(3).map(\.id))
            notes[2].taskID = pack.tasks[1]; notes[3].taskID = pack.tasks[2]
            for var note in notes {
                note.tags = ["journal"]; note.origin = "Example"
                try db.save(note); pack.notes.append(note.id)
            }
            var question = ResearchQuestion(title: "Which moment should open the essay?", taskID: pack.tasks[2])
            question.sourceIDs = Array(pack.notes.prefix(3))
            question.reviewedIDs.insert(pack.notes[0])
            try db.save(question)
            pack.questionID = question.id
            if full {
                let past = [
                    [],
                    ["Edit ferry selects", "Send the lab order", "Pick up frames", "Test the cover layout", "Resize the print", "Check print colors"],
                    ["Review captions", "Choose a typeface"],
                    ["Sort harbor portraits", "Check margins", "Charge batteries", "Write the introduction"],
                    ["Verify route names", "Prepare color samples", "Return borrowed lenses"],
                    ["Plan river access", "Make a contact sheet", "Book a train", "Edit the foreword", "Send a proof", "Pack field notes"],
                    ["Confirm the interview", "Compare paper weights"]
                ]
                for (day, count) in [1,5,2,4,3,6,2].enumerated() {
                    for i in 0..<count {
                        let instant = planner.addingDays(-day, to: now).addingTimeInterval(3600 * Double(8 + i))
                        if day > 0 {
                            var task = WorkItem(title: past[day][i])
                            task.projectID = groups[i % groups.count].id
                            task.completedAt = instant; task.day = planner.addingDays(-day, to: now); task.createdAt = instant.addingTimeInterval(-3600)
                            try db.save(task); pack.tasks.append(task.id)
                        }
                        var session = FocusSession(minutes: 25, now: instant)
                        session.finish(at: instant.addingTimeInterval(1500))
                        try db.save(session); pack.sessions.append(session.id)
                    }
                }
            }
            try db.save(pack)
        }
    }
    func remove(from db: Database) throws {
        for item in try db.all(TaskHandoff.self) where tasks.contains(item.taskID) {
            try db.delete(TaskHandoff.self, id: item.id)
        }
        for var task in try db.all(WorkItem.self) {
            if tasks.contains(task.id) { try db.delete(WorkItem.self, id: task.id) }
            else if let p = task.projectID, projectIDs.contains(p) { task.projectID = nil; try db.save(task) }
        }
        for var note in try db.all(Note.self) {
            if notes.contains(note.id) { try db.delete(Note.self, id: note.id); continue }
            let before = note
            if let id = note.taskID, tasks.contains(id) { note.taskID = nil }
            note.links.removeAll { notes.contains($0) }
            if note != before { try db.save(note) }
        }
        if let questionID { try db.delete(ResearchQuestion.self, id: questionID) }
        for id in sessions { try db.delete(FocusSession.self, id: id) }
        for id in projectIDs { try db.delete(Project.self, id: id) }
        try db.delete(ExamplePack.self, id: id)
    }
}

struct ExampleSheet: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Explore a sample project").font(.title2.bold())
            Text("Field journal is a small photo essay with eight tasks, a milestone, four linked notes and a research question. Try a time block, finish a step or follow a link on the map.")
            Text("Remove the sample from Settings › Data & tools at any time. This won’t connect a model or schedule a routine.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { model.modal = nil }.keyboardShortcut(.cancelAction)
                Button("Add examples") {
                    if model.write({ try ExamplePack.add(to: $0) }) { model.go(.dashboard) }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 445)
    }
}
