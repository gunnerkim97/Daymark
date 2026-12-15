import Foundation
import Combine
#if os(macOS)
import DaymarkCore
import DaymarkSync
private typealias DeviceRecord = DaymarkCore.Record
#else
private typealias DeviceRecord = Record
#endif

enum SharedRecord: String, CaseIterable, Identifiable {
    case task, project, note, habit, diaryEntry
    var id: String { rawValue }
    var title: String {
        switch self {
        case .task: "Tasks and schedule"
        case .project: "Projects and milestones"
        case .note: "Library notes and links"
        case .habit: "Habits and check-ins"
        case .diaryEntry: "Private diary entries"
        }
    }
    var symbol: String {
        switch self {
        case .task: "checkmark.circle"
        case .project: "folder"
        case .note: "doc.text"
        case .habit: "leaf"
        case .diaryEntry: "book.closed"
        }
    }

    static func label(_ kind: String, _ data: Data?) -> String {
        guard let data else { return "Deleted" }
        let decoder = Database.decoder()
        switch Self(rawValue: kind) {
        case .task: return (try? decoder.decode(WorkItem.self, from: data).title) ?? "Task"
        case .project: return (try? decoder.decode(Project.self, from: data).name) ?? "Project"
        case .note: return (try? decoder.decode(Note.self, from: data).title) ?? "Note"
        case .habit: return (try? decoder.decode(Habit.self, from: data).title) ?? "Habit"
        case .diaryEntry: return (try? decoder.decode(DiaryEntry.self, from: data).dayKey) ?? "Diary"
        case nil: return "Record"
        }
    }

    static func validate(_ kind: String, _ id: UUID, _ data: Data) throws {
        let invalid = DaymarkError("Invalid synced record")
        func decode<T: DeviceRecord>(_ type: T.Type) throws -> T {
            let record = try Database.decoder().decode(type, from: data)
            guard type.kind == kind, record.id == id else { throw invalid }
            return record
        }
        switch Self(rawValue: kind) {
        case .task:
            let task = try decode(WorkItem.self)
            try TaskDependencies.validateLinks(of: task)
            try task.recurrence?.validate(for: task.repetition)
            guard !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (1...1440).contains(task.duration), (0...3).contains(task.priority),
                  task.minute.map({ task.day != nil && (0..<1440).contains($0) }) ?? true,
                  task.reminder.map(Reminder.allowedMinutes.contains) ?? true,
                  task.part?.valid(for: id) != false, Set(task.steps.map(\.id)).count == task.steps.count,
                  task.nextID != task.id else { throw invalid }
        case .project:
            let project = try decode(Project.self)
            try RoadmapMilestone.validate(project.milestones ?? [])
        case .note:
            let note = try decode(Note.self)
            try note.meeting?.validate()
            guard note.digest?.isValid != false, note.decision?.valid(in: note) != false,
                  !note.links.contains(note.id), Set(note.links).count == note.links.count else { throw invalid }
        case .habit: try decode(Habit.self).validate()
        case .diaryEntry: try decode(DiaryEntry.self).validate()
        case nil: throw invalid
        }
    }
}

@MainActor final class DeviceSync: ObservableObject {
    static let shared = DeviceSync()
    @Published private(set) var status = SyncStatus()
    @Published private(set) var group: UUID?
    @Published private(set) var active = false
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published private(set) var allowed: Set<String> = ["task", "project"]
    @Published var issue: String?
    private var database: URL?
    private var current: SyncSession?
    private var generation = UUID()
    private var suspended = false
    private let keys = SyncKeychain()
    private let preferences = UserDefaults.standard
    private let work = DispatchQueue(label: "app.daymark.sync.setup", qos: .utility)

    private var identity: UUID {
        if let raw = preferences.string(forKey: "sync.replicaID"), let id = UUID(uuidString: raw) { return id }
        let id = UUID()
        preferences.set(id.uuidString, forKey: "sync.replicaID")
        return id
    }

    /// Tests, previews and developer databases never attach a saved group.
    func attach(_ db: Database) {
        let env = ProcessInfo.processInfo.environment
        guard database == nil, env["DAYMARK_DATABASE"] == nil, env["DAYMARK_PREVIEW"] == nil,
              db.url.standardizedFileURL == Database.defaultURL.standardizedFileURL else { return }
        database = db.url
        if let values = preferences.stringArray(forKey: "sync.kinds") {
            allowed = Set(values).intersection(SyncReplica.supportedKinds)
        }
        guard preferences.bool(forKey: "sync.member") else { return }
        do {
            // A replacement database needs its own receive cursor, even at the same path.
            let attributes = try FileManager.default.attributesOfItem(atPath: db.url.path)
            if let file = attributes[.systemFileNumber] as? NSNumber, let created = attributes[.creationDate] as? Date {
                let fingerprint = file.stringValue + "-" + String(Int(created.timeIntervalSince1970))
                if let old = preferences.string(forKey: "sync.file"), old != fingerprint {
                    preferences.removeObject(forKey: "sync.replicaID")
                    preferences.set(false, forKey: "sync.enabled")
                    issue = "The local workspace has changed. Check its contents before resuming sync."
                }
                preferences.set(fingerprint, forKey: "sync.file")
            }
            guard let invitation = try keys.load() else { throw SyncTransportError.keychain }
            group = invitation.groupID
            enabled = preferences.bool(forKey: "sync.enabled")
            if enabled { connect(invitation) }
        } catch { issue = error.localizedDescription }
    }

    var available: Bool { database != nil }

    func createOrJoin(_ pasted: String?, kinds: Set<String>) {
        guard available, group == nil, !kinds.isEmpty, !busy else { return }
        do {
            let invitation = try pasted.map { try SyncInvitation(paste: $0) } ?? SyncInvitation.create()
            try keys.save(invitation)
            group = invitation.groupID
            preferences.set(true, forKey: "sync.member")
            if let database, let attrs = try? FileManager.default.attributesOfItem(atPath: database.path),
               let file = attrs[.systemFileNumber] as? NSNumber, let created = attrs[.creationDate] as? Date {
                preferences.set(file.stringValue + "-" + String(Int(created.timeIntervalSince1970)), forKey: "sync.file")
            }
            start(kinds)
        } catch { issue = error.localizedDescription }
    }

    func invitation() throws -> String {
        guard let invite = try keys.load(), invite.groupID == group else { throw SyncTransportError.keychain }
        return invite.export()
    }

    func start(_ kinds: Set<String>) {
        guard let group, !busy, !kinds.isEmpty, kinds.isSubset(of: SyncReplica.supportedKinds) else { return }
        do {
            guard let invite = try keys.load(), invite.groupID == group else { throw SyncTransportError.keychain }
            allowed = kinds
            preferences.set(kinds.sorted(), forKey: "sync.kinds")
            preferences.set(true, forKey: "sync.enabled")
            enabled = true
            connect(invite)
        } catch { issue = error.localizedDescription }
    }

    private func connect(_ invitation: SyncInvitation) {
        guard let url = database, !suspended else { return }
        disconnect()
        let token = generation, id = identity, kinds = allowed
        busy = true
        issue = nil
        work.async { [weak self] in
            do {
                let session = try SyncSession(databaseURL: url, deviceID: id, kinds: kinds,
                                              validate: { try SharedRecord.validate($0, $1, $2) }) { [weak self] status in
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == token else { return }
                        self.status = status
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.busy = false
                    do {
                        try session.start(invitation)
                        self.current = session
                        self.active = true
                    } catch { self.issue = error.localizedDescription }
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.busy = false
                    self.issue = error.localizedDescription
                }
            }
        }
    }

    func background(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        if value { disconnect() }
        else if enabled { start(allowed) }
        else if let database, group == nil, preferences.bool(forKey: "sync.member") {
            self.database = nil
            if let db = try? Database(url: database) { attach(db) }
        }
    }

    private func disconnect() {
        generation = UUID()
        current?.stop()
        current = nil
        busy = false
        active = false
        status = SyncStatus()
    }

    func pause(leave: Bool) {
        disconnect()
        enabled = false
        preferences.set(false, forKey: "sync.enabled")
        if let database {
            work.async { [weak self] in
                do { try SyncReplica.pauseTracking(databaseURL: database) }
                catch { Task { @MainActor [weak self] in self?.issue = error.localizedDescription } }
            }
        }
        if leave {
            do {
                try keys.erase()
                preferences.set(false, forKey: "sync.member")
                group = nil
                allowed = ["task", "project"]
                preferences.removeObject(forKey: "sync.kinds")
            } catch { issue = error.localizedDescription }
        }
    }

    func resolve(_ conflict: SyncConflict, alternate: Bool) {
        current?.resolve(conflict, useAlternate: alternate)
    }
}
