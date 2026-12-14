import SwiftUI
import DaymarkCore

struct ListeningClipEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let recording: ListeningRecording
    let original: ListeningClip
    let saved: (ListeningClip) -> Void
    @State private var start: String
    @State private var end: String
    @State private var title: String
    @State private var note: String
    @State private var issue: String?
    @FocusState private var focused: Bool

    init(recording: ListeningRecording, clip: ListeningClip, saved: @escaping (ListeningClip) -> Void) {
        self.recording = recording
        original = clip
        self.saved = saved
        _title = State(initialValue: clip.title)
        _note = State(initialValue: clip.note)
        _start = State(initialValue: ListeningSpan.time(clip.span.start, exact: true))
        _end = State(initialValue: clip.span.end.map { ListeningSpan.time($0, exact: true) } ?? "")
    }

    private var editing: Bool { recording.clips.contains(original) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editing ? "Edit clip" : original.quote == nil ? "New clip" : "Save caption as quote").font(.title3.weight(.semibold))
            Text(recording.title).lineLimit(1).foregroundStyle(.mutedInk)
            if let quote = original.quote {
                VStack(alignment: .leading, spacing: 9) {
                    Label(original.span.label, systemImage: "quote.opening").monospacedDigit().foregroundStyle(.iris)
                    ScrollView { Text(quote).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                        .frame(height: 80)
                }.panel(padding: 12)
            } else {
                ListeningTimes(start: $start, end: $end, duration: recording.duration)
                Text("Leave End blank for a point marker. Times can include milliseconds, like 03:42.500.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            TextField("Clip title", text: $title).textFieldStyle(.roundedBorder).focused($focused)
            TextField("Note or follow-up (optional)", text: $note, axis: .vertical).lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
            if let issue { Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing ? "Save" : original.quote == nil ? "Save clip" : "Save quote", action: save)
                    .keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 478).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { focused = true }
    }

    private func save() {
        do {
            var clip = original
            if clip.quote == nil { clip.span = try ListeningTimes.parse(start, end, duration: recording.duration) }
            clip.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            clip.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            let after = try recording.saving(clip)
            try ListeningService(database: model.db).replace(recording, with: after)
            model.reload()
            dismiss()
            saved(clip)
            model.toast(editing ? "Clip updated" : "Clip saved") { [weak model] in
                model?.write { try ListeningService(database: $0).replace(after, with: recording) }
            }
        } catch { issue = error.localizedDescription }
    }
}

struct ListeningTaskPicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let recording: ListeningRecording
    let clip: ListeningClip
    @State private var title = ""
    @State private var query = ""
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Follow up on a clip").font(.title3.weight(.semibold))
            Label(clip.title, systemImage: "waveform").font(.headline).lineLimit(2)
            Text(clip.span.label).monospacedDigit().foregroundStyle(.mutedInk)
            HStack {
                TextField("Task title", text: $title)
                Button("Create task", action: create)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Creates an unscheduled task with a link back to this clip. Clip notes stay here.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Or link an existing task").font(.headline)
            TextField("Find a task", text: $query)
            let options = model.tasks.lazy.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }.prefix(50)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if options.isEmpty { Text("No matching tasks").foregroundStyle(.mutedInk) }
                    ForEach(Array(options)) { task in
                        Button { link(task) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: task.isDone ? "checkmark.circle" : "circle").foregroundStyle(.mutedInk)
                                Text(task.title).lineLimit(1)
                                Spacer()
                                Image(systemName: "link").foregroundStyle(.brand)
                            }.padding(7).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(task.title)
                    }
                }
            }.frame(height: 142)
            HStack {
                if let issue { Text(issue).foregroundStyle(.coral).lineLimit(3) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 480).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { title = clip.title }
    }

    private func create() {
        guard model.enabled(.tasks) else { return }
        do {
            let receipt = try ListeningService(database: model.db).createTask(for: clip, in: recording, title: title)
            model.reload()
            dismiss()
            model.toast("Created linked task") { [weak model] in
                model?.write { try ListeningService(database: $0).undo(receipt) }
            }
        } catch { issue = error.localizedDescription }
    }

    private func link(_ task: WorkItem) {
        guard model.enabled(.tasks) else { return }
        do {
            var next = clip
            next.taskID = task.id
            let after = try recording.saving(next)
            try ListeningService(database: model.db).replace(recording, with: after)
            model.reload()
            dismiss()
            model.toast("Task linked") { [weak model] in
                model?.write { try ListeningService(database: $0).replace(after, with: recording) }
            }
        } catch { issue = error.localizedDescription }
    }
}

struct ListeningQuotePicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let recording: ListeningRecording
    let clip: ListeningClip
    @State private var question: UUID?
    @State private var issue: String?

    var body: some View {
        let text = clip.quote ?? ""
        let choices = model.enabled(.research) ? model.items(ResearchQuestion.self) : []
        VStack(alignment: .leading, spacing: 14) {
            Text("Save a source").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 7) {
                Text(recording.title).font(.headline).lineLimit(2)
                Label(clip.span.label, systemImage: "quote.opening").monospacedDigit().foregroundStyle(.iris)
                ScrollView { Text(text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(height: 116)
            }.panel(padding: 14)
            Picker("Destination", selection: $question) {
                Text("Library only").tag(nil as UUID?)
                if !choices.isEmpty { Divider() }
                ForEach(choices) { row in Text(row.title).lineLimit(1).tag(Optional(row.id)) }
            }
            Text("Copies the recording title, time and quote into Library. A source can appear in exports and note searches. Audio, other captions and clip notes stay here.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if question != nil {
                Text(text.count <= 1200 && text.utf16.count <= 4800 ?
                     "Also attaches and highlights this passage in Research." : "Also attaches this longer passage as a source in Research.")
                    .font(.callout).foregroundStyle(.tide)
            }
            if let issue { Text(issue).foregroundStyle(.coral).lineLimit(3) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save source") {
                    guard model.enabled(.library) else { return }
                    do {
                        let selected = choices.first { $0.id == question }
                        if question != nil && selected == nil { throw DaymarkError("Choose an available research question.") }
                        try ListeningService(database: model.db).saveQuote(clip, in: recording, question: selected)
                        model.reload()
                        dismiss()
                        model.toast(selected == nil ? "Source saved to Library" : "Source added to Research")
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 490).background(.canvas).foregroundStyle(.ink).tint(.brand)
    }
}

/// A source never contains a path or an executable URL. Resolve its original
/// interval by UUID, including after a rename, with the module switch applied.
struct ListeningSourceLink: View {
    @EnvironmentObject private var model: Workspace
    let note: Note
    var beforeOpen: () -> Void = {}

    var body: some View {
        if model.enabled(.listening), note.origin == "Listening room" {
            let match = model.items(ListeningRecording.self).first { audio in audio.clips.contains { $0.sourceID == note.id } }
            if let audio = match, let clip = audio.clips.first(where: { $0.sourceID == note.id }) {
                VStack(alignment: .leading, spacing: 5) {
                    Button {
                        beforeOpen()
                        model.go(.listening, id: audio.id, section: .listeningClip(clip.id))
                    } label: {
                        Label("Open clip at " + clip.span.label, systemImage: "waveform").monospacedDigit()
                    }.buttonStyle(.link).help(audio.title)
                    if note.body != clip.quote {
                        Label("This source differs from the saved quote.", systemImage: "pencil")
                            .font(.callout).foregroundStyle(.amber)
                    }
                }
            } else {
                Label("Original clip unavailable", systemImage: "waveform.slash").font(.callout).foregroundStyle(.mutedInk)
            }
        }
    }
}
