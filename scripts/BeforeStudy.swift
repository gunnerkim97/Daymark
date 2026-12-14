import Foundation
import DaymarkCore

@main struct BeforeStudy {
    static func main() throws {
        guard CommandLine.arguments.count == 2, let count = Int(CommandLine.arguments[1]),
              (3...50_000).contains(count) else {
            throw DaymarkError("Choose between 3 and 50,000 tasks.")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("BeforeStudy.sqlite"))
        let service = BeforeService(database: db)
        let gallery = Project(name: "Gallery"), studio = Project(name: "Gallery")
        try db.save(gallery)
        try db.save(studio)
        var chosen = UUID(), similar = UUID()
        let epoch = Date()
        try db.transaction {
            // Each block contains one exact match, one same-name project and
            // several similar tags in each project.
            for i in 0..<count {
                var work = WorkItem(title: "Job \(i) – 전시 도록")
                work.tags = [i % 40 < 2 ? "print" : "printer", "photo", "월요일"]
                work.projectID = i % 2 == 0 ? gallery.id : studio.id
                work.day = epoch
                work.duration = 30
                work.minute = 480 + (i % 8) * 60
                try db.storeTask(work)
                if i == 0 { chosen = work.id }
                if i == 2 { similar = work.id }
            }
        }
        guard let task = try db.get(WorkItem.self, id: chosen) else { throw DaymarkError("Missing fixture.") }
        let setup = Date()
        print("Created \(count) jobs in \(-epoch.timeIntervalSinceNow) s")
        let check = try service.preview(task: task, condition: .tag("print"), moment: .focus,
                                        instruction: .personal("Check the fold."))
        try service.save(check)
        let expected = (count + 39) / 40
        guard check.topic.matches.count == expected else { throw DaymarkError("Unexpected match count.") }
        print("Reviewed and saved \(expected) matches in \(-setup.timeIntervalSinceNow) s")
        let name = ["selected task", "near miss", "all matching tasks"]
        for n in 0..<3 {
            var times = [Double]()
            let probes = n == 2 ? 9 : 50
            for i in 0...probes {
                let start = DispatchTime.now().uptimeNanoseconds
                try autoreleasepool {
                    let board = try service.board(for: n == 2 ? nil : n == 0 ? chosen : similar, moment: .focus, now: epoch)
                    let expectedCount = n == 2 ? expected : n == 0 ? 1 : 0
                    guard board.today.count == expectedCount else { throw DaymarkError("Unexpected tasks.") }
                }
                if i > 0 { times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
            }
            let values = times.sorted()
            print("\(name[n]) \(probes) calls, median \(values[probes/2]) ms, max \(values[probes-1]) ms")
        }
        guard try db.all(MemoryPolicy.self).isEmpty else { throw DaymarkError("Unexpected Memory settings.") }
    }
}
