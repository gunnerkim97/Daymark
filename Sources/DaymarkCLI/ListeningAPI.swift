import Foundation
import DaymarkCore

extension Command {
    static var listening: [Command] {
        let start = Field("start", "Inclusive start in milliseconds.", .integer, required: true,
                          bounds: 0...(ListeningRecording.limit - 1))
        return [
            Command("listen list", "Recording titles, lengths and review counts. No file or transcript access.", .read, Field.paging),
            Command("listen clips", "Inspect clip links, review state and millisecond offsets. No transcript access.", .read, [
                .id, Field("state", "Filter by clip review state.", options: ["open", "reviewed"])
            ] + Field.paging),
            Command("listen cues", "Read only the caption excerpt explicitly shared in the desktop app.", .read, [
                .id, Field("grant", "Current shared excerpt UUID from listen clips.", required: true),
                Field("includeText", "Set true to request this transcript excerpt.", .boolean, required: true)
            ] + Field.paging),
            Command("listen mark", "Add an open point marker or range. Cannot review, quote, play audio or access files.", .write, [
                .id, .title, start,
                Field("end", "Optional exclusive end in milliseconds.", .integer, bounds: 1...ListeningRecording.limit),
                Field("ifVersion", "Version from listen clips.", required: true),
                Field("notes", "Private annotation."), .task
            ])
        ]
    }
}

extension DaymarkAPI {
    func listening(_ command: String, _ p: Parameters) throws -> Object {
        func summary(_ audio: ListeningRecording) throws -> Object {
            try audio.validate()
            return ["id": audio.id.uuidString, "title": audio.title, "version": try Wire.digest(audio),
                    "durationMs": audio.duration, "open": audio.open.count, "clips": audio.clips.count]
        }
        if command == "listen list" { return try p.page(db.all(ListeningRecording.self), transform: summary) }
        let audio = try fetch(ListeningRecording.self, p.id())
        var result = try summary(audio)
        switch command {
        case "listen clips":
            let state = p.string("state")
            let clips = audio.clips.filter { state.isEmpty || $0.reviewed == (state == "reviewed") }
            let page = p.page(clips) { clip -> Object in
                var row: Object = ["id": clip.id.uuidString, "startMs": clip.span.start,
                                   "state": clip.reviewed ? "reviewed" : "open",
                                   "link": DaymarkLink.clip(audio.id, clip.id).address]
                if let end = clip.span.end { row["endMs"] = end }
                if let task = clip.taskID { row["task"] = task.uuidString }
                if let source = clip.sourceID { row["source"] = source.uuidString }
                return row
            }
            result.merge(page) { _, value in value }
            if let shared = try db.get(ListeningCaptions.self, id: audio.id)?.shared, let end = shared.span.end {
                result["sharedExcerpt"] = ["grant": shared.id.uuidString, "startMs": shared.span.start, "endMs": end] as Object
            }
        case "listen cues":
            guard p.flag("includeText") else { throw DaymarkError("Request shared captions with includeText.") }
            let captions = try fetch(ListeningCaptions.self, audio.id)
            let matching = try captions.sharedCues(grant: p.id("grant"), duration: audio.duration)
            let page = p.page(matching) { cue -> Object in
                ["startMs": cue.start, "endMs": cue.end, "text": cue.text]
            }
            result.merge(page) { _, value in value }
            result["grant"] = try p.id("grant").uuidString
        case "listen mark":
            try p.checkVersion(audio)
            let span = ListeningSpan(p.integer("start"), p.has("end") ? p.integer("end") : nil)
            var marker = ListeningClip(title: p.string("title"), span: span, note: p.string("notes"))
            marker.taskID = try p.optionalID("task")
            let after = try audio.saving(marker)
            try ListeningService(database: db).replace(audio, with: after)
            result = try summary(after)
            result["marker"] = marker.id.uuidString
            result["link"] = DaymarkLink.clip(audio.id, marker.id).address
        default: throw DaymarkError("Unknown listening command.")
        }
        return result
    }
}
