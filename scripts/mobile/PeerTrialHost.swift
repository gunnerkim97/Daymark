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
            if role == "mac" && paths.count == 3 {
                try run(peer, mobile: Array(paths.dropFirst()))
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

    static func run(_ host: TrialPeer, mobile: [URL]) throws {
        defer { host.session.stop() }

        func signal(_ name: String, _ data: Data = Data("ok".utf8)) throws {
            for folder in mobile {
                try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            }
        }
        func awaitBoth(_ name: String) throws {
            try host.wait("waiting for \(name)") {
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
        updated.title = host.finalTitle
        try host.db.storeTask(updated)
        try awaitBoth("verified")
        try host.verifyFinal()
        try signal("finish")
        try awaitBoth("stopped")
        print("Passed Mac reconnection, catch-up and final task update on all devices")
    }
}
