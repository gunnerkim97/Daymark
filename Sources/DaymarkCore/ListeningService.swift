import Foundation

public struct ListeningService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }
    private var changed: DaymarkError {
        DaymarkError("The recording changed in another window or tool. Review it again.")
    }

    private func check(_ recording: ListeningRecording) throws {
        guard try database.get(ListeningRecording.self, id: recording.id) == recording else { throw changed }
    }

    public func add(_ recording: ListeningRecording, media: ListeningMedia, captions: ListeningCaptions?) throws {
        try recording.validate()
        guard media.matches(recording), captions == nil || captions?.id == recording.id, recording.clips.isEmpty else {
            throw changed
        }
        try database.transaction {
            guard try database.get(ListeningRecording.self, id: recording.id) == nil,
                  try database.get(ListeningCaptions.self, id: recording.id) == nil,
                  try database.get(ListeningMedia.self, id: recording.id) == nil else { throw changed }
            try database.save(recording)
            try database.save(media)
            if let captions { try database.save(captions) }
        }
    }

    public func relink(_ recording: ListeningRecording, previous: ListeningMedia?, to media: ListeningMedia) throws {
        try database.transaction {
            try check(recording)
            guard media.matches(recording), try database.get(ListeningMedia.self, id: recording.id) == previous else { throw changed }
            try database.save(media)
        }
    }

    /// Check the row revision cheaply when another window edits caption
    /// access. Avoid decoding a full transcript for unrelated task writes.
    public func captionSequence(for recording: UUID) throws -> Int64 {
        try database.proposalSequence(ListeningCaptions.self, id: recording) ?? 0
    }

    public func changeCaptions(for recording: ListeningRecording, revision: UUID?, to replacement: ListeningCaptions?) throws {
        try database.transaction {
            try check(recording)
            guard try database.get(ListeningCaptions.self, id: recording.id)?.revision == revision else {
                throw DaymarkError("The captions changed. Reopen the recording before replacing them.")
            }
            if let replacement {
                guard replacement.id == recording.id else { throw changed }
                try database.save(replacement)
            } else { try database.delete(ListeningCaptions.self, id: recording.id) }
        }
    }

    public func delete(_ recording: ListeningRecording, media: ListeningMedia?, revision: UUID?) throws {
        try database.transaction {
            try check(recording)
            guard try database.get(ListeningCaptions.self, id: recording.id)?.revision == revision,
                  try database.get(ListeningMedia.self, id: recording.id) == media else { throw changed }
            try database.delete(ListeningCaptions.self, id: recording.id)
            try database.delete(ListeningMedia.self, id: recording.id)
            try database.delete(ListeningRecording.self, id: recording.id)
        }
    }

    public func replace(_ before: ListeningRecording, with after: ListeningRecording) throws {
        try after.validate()
        guard before.id == after.id, before.matchCode == after.matchCode, before.duration == after.duration else { throw changed }
        try database.transaction {
            try check(before)
            let previous = Dictionary(uniqueKeysWithValues: before.clips.map { ($0.id, $0) })
            for clip in after.clips {
                let old = previous[clip.id]
                if let task = clip.taskID, old?.taskID != task, try database.get(WorkItem.self, id: task) == nil {
                    throw DaymarkError("That task is no longer available.")
                }
                if let source = clip.sourceID, old?.sourceID != source, try database.get(Note.self, id: source) == nil {
                    throw DaymarkError("That source is no longer available.")
                }
                if let quote = clip.quote, old == nil {
                    guard let captions = try database.get(ListeningCaptions.self, id: before.id),
                          captions.cues.contains(where: { $0.span == clip.span && $0.text == quote }) else {
                        throw DaymarkError("The caption changed. Select the passage again.")
                    }
                }
            }
            try database.save(after)
        }
    }

    /// The original saved quote survives undo even if its captions are gone.
    /// A caller cannot forge this receipt for a new, unverified excerpt.
    public struct RemovedClip: Sendable {
        fileprivate let before: ListeningRecording
        fileprivate let after: ListeningRecording
    }

    public func remove(_ clip: ListeningClip, from recording: ListeningRecording) throws -> RemovedClip {
        guard recording.clips.contains(clip) else { throw changed }
        let after = recording.removing(clip)
        try replace(recording, with: after)
        return RemovedClip(before: recording, after: after)
    }

    public func undo(_ receipt: RemovedClip) throws {
        try database.transaction {
            try check(receipt.after)
            try database.save(receipt.before)
        }
    }

    public struct TaskReceipt: Sendable {
        let before: ListeningRecording
        let after: ListeningRecording
        public let task: WorkItem
    }

    public func createTask(for clip: ListeningClip, in recording: ListeningRecording, title: String) throws -> TaskReceipt {
        guard clip.taskID == nil, recording.clips.contains(clip) else { throw changed }
        var task = WorkItem(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        try ListeningRecording.checkTitle(task.title)
        task.createdAt = Date(timeIntervalSince1970: floor(task.createdAt.timeIntervalSince1970))
        var update = clip
        update.taskID = task.id
        let after = try recording.saving(update)
        return try database.transaction {
            try database.storeTask(task)
            try replace(recording, with: after)
            return TaskReceipt(before: recording, after: after, task: task)
        }
    }

    public func undo(_ receipt: TaskReceipt) throws {
        try database.transaction {
            guard try database.get(WorkItem.self, id: receipt.task.id) == receipt.task else {
                throw DaymarkError("The task changed. Your work was kept.")
            }
            try replace(receipt.after, with: receipt.before)
            try Triage(database: database).ensureUnlinked([receipt.task.id])
            try database.delete(WorkItem.self, id: receipt.task.id)
        }
    }

    /// Copy just the chosen quotation to a Library source. An optional
    /// Research question and its new highlight commit in the same transaction.
    @discardableResult
    public func saveQuote(_ clip: ListeningClip, in recording: ListeningRecording,
                          question: ResearchQuestion?) throws -> UUID {
        guard let text = clip.quote, recording.clips.contains(clip) else { throw changed }
        var note = Note(title: recording.title + "  " + clip.span.label, body: text)
        note.origin = "Listening room"
        note.tags = ["quote"]
        var update = clip
        update.sourceID = note.id
        let after = try recording.saving(update)
        return try database.transaction {
            try check(recording)
            if let existing = clip.sourceID, try database.get(Note.self, id: existing) != nil {
                throw DaymarkError("Open the existing source in Library.")
            }
            if let question {
                let service = ResearchService(database: database)
                try service.addSource(note, to: question)
                if text.count <= 1200, text.utf16.count <= 4800 {
                    guard let latest = try database.get(ResearchQuestion.self, id: question.id) else { throw changed }
                    try service.highlight(note, in: latest, range: NSRange(location: 0, length: text.utf16.count), comment: "")
                }
            } else { try LibraryDocuments.save(note, replacing: nil, in: database) }
            try replace(recording, with: after)
            return note.id
        }
    }
}
