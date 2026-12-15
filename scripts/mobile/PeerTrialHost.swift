import Foundation

/// Compiled into a disposable executable by check-peers.sh. This entry point
/// never launches Daymark or attaches a saved invitation or workspace.
@main
enum PeerTrialHost {
    static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.count >= 3, let token = UUID(uuidString: args[0]) else {
                throw TrialPeer.Failure(stage: "invalid trial arguments")
            }
            let role = args[1]
            let paths = args.dropFirst(2).map { URL(fileURLWithPath: $0, isDirectory: true) }
            guard let root = paths.first, paths.allSatisfy({ $0.lastPathComponent == "DaymarkPeers-" + token.uuidString }),
                  FileManager.default.fileExists(atPath: root.path) else {
                throw TrialPeer.Failure(stage: "invalid scratch directories")
            }
            let db = try Database(url: root.appendingPathComponent("Trial.sqlite"))
            let peer = try TrialPeer(database: db, token: token, directory: root)
            if ["mac", "timing", "screen"].contains(role) && paths.count == 3 {
                try run(peer, mobile: Array(paths.dropFirst()), mode: role)
            } else if ["phone", "pad"].contains(role) && paths.count == 1 {
                // Script self-test on a host without simulator runtimes.
                try peer.mobile(role: role, directory: root)
            } else {
                throw TrialPeer.Failure(stage: "invalid trial role")
            }
        } catch {
            let reason = (error as? TrialPeer.Failure)?.stage ?? "trial setup, storage or session failure"
            FileHandle.standardError.write(Data("Peer trial failed at \(reason).\n".utf8))
            exit(1)
        }
    }

    static func run(_ host: TrialPeer, mobile: [URL], mode: String) throws {
        defer { host.session.stop() }

        func signal(_ name: String, _ data: Data = Data("ok".utf8)) throws {
            for folder in mobile {
                try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            }
        }
        func awaitBoth(_ name: String, poll: TimeInterval = 0.05) throws {
            try host.wait("waiting for \(name)", poll: poll) {
                for (index, folder) in mobile.enumerated() {
                    let url = folder.appendingPathComponent("failed")
                    if let reason = try? String(contentsOf: url, encoding: .utf8) {
                        let peer = index == 0 ? "phone" : "pad"
                        throw TrialPeer.Failure(stage: "\(peer) \(reason.prefix(100))")
                    }
                }
                return mobile.allSatisfy { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }
            }
        }
        let invite = try SyncInvitation.create()
        var task = WorkItem(title: host.title)
        task.id = host.token
        task.day = host.day
        task.minute = 840
        task.duration = 45
        try host.db.storeTask(task)
        let local = try host.start(invite)
        try signal("invite", Data(invite.export().utf8))
        try awaitBoth("offer")
        let others = try mobile.map { folder in
            try JSONDecoder().decode(TrialPeer.Offer.self, from: Data(contentsOf: folder.appendingPathComponent("offer")))
        }
        let offers = [local] + others
        try signal("mesh", JSONEncoder().encode(offers))
        try host.discover(offers)
        try awaitBoth("connected")
        try host.wait("receive phone completion and pad note") {
            try host.task()?.isDone == true && host.note()?.body == host.firstNote
        }
        print("Passed three-peer negotiation, Mac task, phone completion and tablet note")
        host.session.stop()
        try awaitBoth("direct")
        guard try host.note()?.body == host.firstNote, try host.habit() == nil else {
            throw TrialPeer.Failure(stage: "isolating disconnected Mac")
        }
        print("Passed phone and tablet updates with the Mac disconnected")
        let reconnect = try [host.start(invite)] + others
        try signal("rejoin", JSONEncoder().encode(reconnect))
        try host.discover(reconnect)
        try host.wait("Mac catch-up") { try host.correctOfflineRecords() }
        guard var updated = try host.task() else { throw TrialPeer.Failure(stage: "load updated task") }
        if mode == "timing" { try signal("measure") }
        updated.title = host.finalTitle
        try host.db.storeTask(updated)
        try awaitBoth("verified")
        try host.verifyFinal()
        if mode == "timing" {
            var times = [Double]()
            for sample in 1...TrialPeer.timingSamples {
                // Vary the save phase relative to the half-second sender tick.
                Thread.sleep(forTimeInterval: Double((sample * 137) % 500) / 1000)
                updated.title = TrialPeer.timingTitle(sample)
                let start = DispatchTime.now().uptimeNanoseconds
                try host.db.storeTask(updated)
                try awaitBoth("seen-\(sample)", poll: 0.01)
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                times.append(Double(elapsed) / 1_000_000)
            }
            updated.title = host.finalTitle
            try host.db.storeTask(updated)
            try awaitBoth("restored")
            try host.verifyFinal()
            let ordered = times.sorted()
            let median = (ordered[(times.count - 1) / 2] + ordered[times.count / 2]) / 2
            let p95 = ordered[Int(ceil(Double(times.count) * 0.95)) - 1]
            print("Save through confirmation from both peers, milliseconds:", times.map { Int($0.rounded()) })
            print(String(format: "%d edits, median %.1f ms, p95 %.1f ms, maximum %.1f ms",
                         times.count, median, p95, ordered[times.count - 1]))
        } else if mode == "screen" {
            // The completed test task normally disappears from Open. Reopen
            // it at its existing early date, then rename that same row.
            var visible = updated
            visible.completedAt = nil
            for step in TrialPeer.screenSteps {
                visible.title = step.title
                try host.db.storeTask(visible)
                try awaitBoth(step.name + ".png")
            }
            try host.db.storeTask(updated)
            try awaitBoth("screen-restored")
            try host.verifyFinal()
        }
        try signal("finish")
        try awaitBoth("stopped")
        print("Passed Mac reconnection, catch-up and final task update on all devices")
        if mode == "screen" {
            for (device, folder) in zip(["iPhone", "iPad"], mobile) {
                for step in TrialPeer.screenSteps {
                    let file = folder.appendingPathComponent(step.name + ".png")
                    let otherTitles = TrialPeer.screenSteps.filter { $0.name != step.name }.map(\.title)
                    guard try PeerScreenCheck.matches(file, expected: step.title, excluded: otherTitles) else {
                        throw TrialPeer.Failure(stage: "\(device) Tasks screen \(step.name) rename")
                    }
                }
                print("Passed \(device) Tasks screen before and after the remote rename")
            }
        }
    }
}
