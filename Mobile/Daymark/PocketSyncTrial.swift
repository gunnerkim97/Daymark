#if DEBUG
import Foundation
import Network

#if os(iOS)
import UIKit

@MainActor
enum PocketSyncTrial {
    private static var started = false

    static func run(_ store: PocketStore) {
        #if targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        guard !started, env["DAYMARK_MOBILE_PREVIEW"] == "1", env["DAYMARK_MOBILE_PEER_TRIAL"] == "1",
              let token = UUID(uuidString: env["DAYMARK_MOBILE_PEER_ID"] ?? ""),
              let role = env["DAYMARK_MOBILE_PEER_ROLE"], ["phone", "pad"].contains(role) else { return }
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let directory = temp.appendingPathComponent("DaymarkPeers-" + token.uuidString)
        let db = store.database
        let file = db.url.resolvingSymlinksInPath()
        let folder = file.deletingLastPathComponent()
        guard file.lastPathComponent == "Sample.sqlite", UUID(uuidString: folder.lastPathComponent) != nil,
              folder.deletingLastPathComponent().path == temp.path,
              directory.resolvingSymlinksInPath().path == directory.path,
              FileManager.default.fileExists(atPath: directory.path) else { return }
        started = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let peer = try TrialPeer(database: db, token: token, directory: directory)
                if env["DAYMARK_PEER_SCREEN"] == "1" {
                    try peer.mobile(role: role, directory: directory) { title in
                        try capture(title: title, peer: peer, store: store)
                    }
                } else {
                    try peer.mobile(role: role, directory: directory)
                }
            } catch {
                // Never place arbitrary errors, workspace contents or the invitation in a report.
                let reason = (error as? TrialPeer.Failure)?.stage ?? "session or database"
                try? Data(reason.utf8).write(to: directory.appendingPathComponent("failed"), options: .atomic)
            }
        }
        #endif
    }

    #if targetEnvironment(simulator)
    // No refresh calls here. Only the ordinary foreground tick can make
    // the new title reach the observable store backing the visible list.
    private nonisolated static func capture(title: String, peer: TrialPeer, store: PocketStore) throws -> Data {
        try peer.wait("publish remote change to Tasks") {
            DispatchQueue.main.sync {
                store.tasks.contains { $0.id == peer.token && !$0.isDone && $0.title == title }
            }
        }
        // Let SwiftUI finish its list transition. Capture only the active
        // preview's own window, never the simulator display or other apps.
        Thread.sleep(forTimeInterval: 0.4)
        return try DispatchQueue.main.sync {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                    .first(where: { $0.activationState == .foregroundActive }),
                  let window = scene.keyWindow, !window.isHidden, !window.bounds.isEmpty,
                  store.tasks.contains(where: { $0.id == peer.token && !$0.isDone && $0.title == title }) else {
                throw TrialPeer.Failure(stage: "active Tasks window")
            }
            var rendered = false
            let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
                rendered = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard rendered, !png.isEmpty else { throw TrialPeer.Failure(stage: "render Tasks window") }
            return png
        }
    }
    #endif
}
#endif

#if targetEnvironment(simulator) || DAYMARK_SYNC_TRIAL_HOST
/// Coordination files carry disposable pairing material, endpoints and
/// progress flags. The optional screen trial outputs synthetic window PNGs.
/// All test records must pass through an authenticated SyncSession.
final class TrialPeer {
    struct Failure: Error { let stage: String }
    struct Offer: Codable {
        let alias: String
        let port: UInt16
    }

    private final class Progress: @unchecked Sendable {
        let lock = NSLock()
        private var status = SyncStatus()
        func receive(_ value: SyncStatus) { lock.withLock { status = value } }
        var latest: SyncStatus { lock.withLock { status } }
    }
    private let progress = Progress()
    let db: Database
    let token: UUID
    let day: Date
    let session: SyncSession
    let directory: URL
    private var group: SyncInvitation?
    private var networkStatus = ""
    let title = "인터뷰 원고 검토"
    let finalTitle = "Interview reviewed"
    let firstNote = "Proof ready"
    let offlineNote = "태블릿에서 반영한 수정"
    var habitTitle: String { "Reading " + token.uuidString }
    var status: SyncStatus { progress.latest }

    init(database: Database, token: UUID, directory: URL) throws {
        self.db = database
        self.token = token
        self.directory = directory
        guard let day = DiaryDay.date("2025-11-02") else { throw Failure(stage: "date") }
        self.day = day
        let target = progress
        session = try SyncSession(databaseURL: database.url, deviceID: UUID(),
                                  kinds: ["task", "note", "habit"], loopbackOnly: true,
                                  validate: { try SharedRecord.validate($0, $1, $2) },
                                  update: { target.receive($0) })
    }

    // Only synthetic stage names, counters and loopback ports. Never save
    // an alias, key, invitation, record bytes or arbitrary error text here.
    private func report(_ stage: String) {
        let state = status
        let message = "\(stage) peers=\(state.peerCount) kinds=\(state.sharedKinds.count) " +
            "sent=\(state.sent) received=\(state.received) conflicts=\(state.conflicts.count) " +
            "error=\(state.problem != nil) \(networkStatus)\n"
        try? Data(message.utf8).write(to: directory.appendingPathComponent("state"), options: .atomic)
    }

    func wait(_ stage: String, poll: TimeInterval = 0.05, until condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        var nextReport = Date.distantPast
        repeat {
            if Date() >= nextReport {
                report(stage)
                nextReport = Date().addingTimeInterval(2)
            }
            if try condition() { return }
            Thread.sleep(forTimeInterval: poll)
        } while Date() < deadline
        throw Failure(stage: stage)
    }

    func start(_ invite: SyncInvitation) throws -> Offer {
        group = invite
        try session.start(invite)
        try wait("start loopback listener") { session.transport.loopbackRecord != nil }
        guard let (name, port) = session.transport.loopbackRecord else { throw Failure(stage: "loopback listener") }
        return Offer(alias: name, port: port.rawValue)
    }

    func discover(_ offers: [Offer]) throws {
        guard let group, let local = session.transport.loopbackRecord,
              offers.count == 3, Set(offers.map(\.alias)).count == 3 else { throw Failure(stage: "offers") }
        networkStatus = "local=\(local.1.rawValue)"
        let records = try offers.map { offer -> (String, NWEndpoint.Port) in
            guard offer.port > 0, let port = NWEndpoint.Port(rawValue: offer.port) else {
                throw Failure(stage: "port")
            }
            guard SyncAlias(name: offer.alias, invitation: group) != nil else {
                throw Failure(stage: "invitation proof")
            }
            if offer.alias != local.0 {
                networkStatus += " \(local.0 < offer.alias ? "dial" : "accept")=\(offer.port)"
            }
            return (offer.alias, port)
        }
        session.transport.discoverLoopback(records)
        try wait("authenticate both peers") {
            status.peerCount == 2 && status.sharedKinds == ["task", "note", "habit"]
        }
    }

    func task() throws -> WorkItem? { try db.get(WorkItem.self, id: token) }
    func note() throws -> Note? { try db.all(Note.self).first { $0.taskID == token } }
    func habit() throws -> Habit? { try db.all(Habit.self).first { $0.title == habitTitle } }
    func correctOfflineRecords() throws -> Bool {
        try note()?.body == offlineNote && habit()?.logs.first?.amount == 2
    }
    func verifyFinal() throws {
        try wait("complete round trip") {
            guard let item = try task() else { return false }
            return try item.title == finalTitle && item.isDone && item.minute == 840 &&
                correctOfflineRecords() && status.conflicts.isEmpty && status.problem == nil &&
                status.received > 0 && status.sent > 0
        }
    }

    // Simulator/host fixtures only. Each observer must actually read each
    // distinct saved title. A progress update alone is not an acknowledgment.
    static let timingSamples = 30
    static func timingTitle(_ sample: Int) -> String { "Sync timing sample \(sample)" }

    static let screenSteps = [(name: "before", title: "Order paper samples"),
                              (name: "after", title: "Book studio visit")]

    func mobile(role: String, directory: URL, capture: ((String) throws -> Data)? = nil) throws {
        func read(_ name: String) throws -> Data {
            let url = directory.appendingPathComponent(name)
            try wait(name) { FileManager.default.fileExists(atPath: url.path) }
            return try Data(contentsOf: url)
        }
        func signal(_ name: String, _ value: Data = Data("ok".utf8)) throws {
            try value.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
        defer { session.stop() }
        let invite = try SyncInvitation(paste: String(decoding: read("invite"), as: UTF8.self))
        try FileManager.default.removeItem(at: directory.appendingPathComponent("invite"))
        try signal("offer", JSONEncoder().encode(start(invite)))
        try discover(JSONDecoder().decode([Offer].self, from: read("mesh")))
        try wait("read Mac task") {
            guard let item = try task() else { return false }
            return item.title == title && item.minute == 840 && item.belongs(to: day)
        }
        if role == "phone" {
            _ = try db.setCompleted(token, done: true, at: day.addingTimeInterval(16 * 3600))
        } else {
            try wait("read phone completion") { try task()?.isDone == true }
            var value = Note(title: "Proof", body: firstNote)
            value.taskID = token
            try db.save(value)
        }
        try wait("read tablet note") { try note()?.body == firstNote }
        try signal("connected")
        try wait("Mac disconnect") { status.peerCount == 1 }
        if role == "pad" {
            guard var value = try note() else { throw Failure(stage: "find tablet note") }
            value.body = offlineNote
            try db.save(value)
        } else {
            try wait("read offline pad edit") { try note()?.body == offlineNote }
            let item = try Habit(title: habitTitle, unit: "pages", goal: .init(from: day, target: 2))
                .recording(day: day, amount: 2)
            try HabitService(database: db).replace(nil, with: item)
        }
        try wait("direct phone and pad exchange") { try correctOfflineRecords() }
        try signal("direct")
        try discover(JSONDecoder().decode([Offer].self, from: read("rejoin")))
        try verifyFinal()
        try signal("verified")
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent("measure").path) {
            for sample in 1...Self.timingSamples {
                try wait("observe saved task \(sample)", poll: 0.01) {
                    try task()?.title == Self.timingTitle(sample)
                }
                try signal("seen-\(sample)")
            }
            try verifyFinal()
            try signal("restored")
        }
        if let capture {
            for step in Self.screenSteps {
                let png = try capture(step.title)
                try signal(step.name + ".png", png)
            }
            try verifyFinal()
            try signal("screen-restored")
        }
        _ = try read("finish")
        session.stop()
        try signal("stopped")
    }
}
#endif
#endif
