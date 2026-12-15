import Foundation

public extension Note {
    /// Imported or edited text always remains authoritative.
    var displayMeeting: MeetingRecord? {
        guard digest == nil, let meeting, (try? meeting.validate()) != nil, body == meeting.markdown else { return nil }
        return meeting
    }

    /// A task can appear as context, an action and an agenda topic at once.
    var relatedTaskIDs: [UUID] {
        var ids = taskID.map { [$0] } ?? []
        if let record = displayMeeting {
            ids += record.actions.compactMap(\.taskID).filter { $0 != taskID }
            for id in record.preparation?.taskIDs ?? [] where !ids.contains(id) { ids.append(id) }
        }
        return ids
    }
}

#if !os(iOS)
public struct MeetingDraft: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let original: Note?
    public var title: String
    public var meeting: MeetingRecord
    public var links: [UUID]
    public var taskID: UUID?
    public var tags: [String]
    // Ephemeral snapshots apply only until the first save after preparation.
    var prepReview: MeetingPrepPlan?

    public mutating func removeAgendaProject() { meeting.preparation?.projectID = nil }
    public mutating func removeAgendaTask(_ id: UUID) { meeting.preparation?.taskIDs.removeAll { $0 == id } }
    public mutating func clearAgendaLinks() {
        meeting.preparation = nil
    }

    public init(day: Date = Date()) {
        id = UUID()
        original = nil
        title = ""
        meeting = MeetingRecord(day: day)
        links = []
        tags = []
    }

    public init(note: Note) {
        id = note.id
        original = note
        title = note.title
        meeting = note.displayMeeting ?? MeetingRecord(day: note.createdAt)
        taskID = note.taskID
        links = note.links
        tags = note.tags
    }

    public var pending: [MeetingAction] { meeting.actions.filter { $0.taskID == nil } }

    func materialize() throws -> Note {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 8192, !clean.contains("\0") else {
            throw DaymarkError("Give the meeting a title of up to 8,192 characters.")
        }
        guard tags.count <= 1000, tags.allSatisfy({ $0.utf8.count <= 4096 && !$0.contains("\0") }),
              links.count <= 5000, Set(links).count == links.count, !links.contains(id) else {
            throw DaymarkError("Check this meeting's tags and linked notes.")
        }
        try meeting.validate()
        var note = original ?? Note(title: clean)
        note.id = id
        note.title = clean
        note.tags = tags
        note.body = meeting.markdown
        note.meeting = meeting
        note.origin = "Meeting"
        note.taskID = taskID
        note.links = links
        return note
    }
}

#endif
