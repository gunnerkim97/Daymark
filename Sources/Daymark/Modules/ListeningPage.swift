import SwiftUI
import DaymarkCore

struct ListeningPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var adding = false
    @State private var displayed: UUID?

    var body: some View {
        let list = model.items(ListeningRecording.self)
        Group {
            if let audio = list.first(where: { $0.id == (model.selection ?? displayed) }) ?? list.first {
                ListeningDesk(recording: audio, muted: model.isPreview, add: { adding = true }).id(audio.id)
                    .onAppear { displayed = audio.id }
            } else {
                VStack(spacing: 15) {
                    Image(systemName: "waveform").font(.system(size: 39)).foregroundStyle(.tide)
                    Text("Find your way back to a moment").font(.title3.weight(.semibold))
                    Text("Choose a local recording to mark a passage, loop it or add a follow-up. With WebVTT captions you can search and save exact quotes.")
                        .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                        .frame(maxWidth: 352).fixedSize(horizontal: false, vertical: true)
                    Button("Add recording…", systemImage: "plus") { adding = true }.buttonStyle(.borderedProminent).keyboardShortcut("o")
                }.frame(maxWidth: .infinity).padding(.vertical, 50).panel()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .sheet(isPresented: $adding) { ListeningImport { model.go(.listening, id: $0) } }
    }
}

private struct ListeningDesk: View {
    @EnvironmentObject private var model: Workspace
    let recording: ListeningRecording
    let add: () -> Void
    @StateObject private var player: ListeningPlayer
    @State private var timeline: ListeningTimeline?
    @State private var loadedCaptionSequence: Int64?
    @State private var selection: UUID?
    @State private var openOnly = false
    @State private var clipsTab = false
    @State private var sheet: Draft?
    @State private var deleting: Removal?
    @State private var renaming: ListeningRecording?
    @State private var name = ""

    private struct Draft: Identifiable {
        enum Mode {
            case file(ListeningImport.Purpose)
            case sharing(ListeningCaptions, ListeningSpan), shortcuts
            case clip(ListeningClip), task(ListeningClip), source(ListeningClip), request(ListeningClip)
        }
        let id = UUID()
        let original: ListeningRecording
        let mode: Mode
    }
    private struct Removal {
        let original: ListeningRecording
        var clip: ListeningClip?
        var captionsOnly = false
        var media: ListeningMedia?
        var revision: UUID?
        var title: String { clip != nil ? "Delete clip" : captionsOnly ? "Remove captions" : "Delete recording" }
        var warning: String {
            if let clip { return "Remove “" + clip.title + "” and its notes? Linked tasks and saved sources will stay in place." }
            if captionsOnly { return "Remove the transcript from Daymark? Saved clips and the original .vtt file will stay in place." }
            return "Permanently remove “" + original.title + "”, its markers, notes and captions from Daymark? Original files, linked tasks and saved sources will stay in place."
        }
    }

    init(recording: ListeningRecording, muted: Bool, add: @escaping () -> Void) {
        self.recording = recording
        self.add = add
        _player = StateObject(wrappedValue: ListeningPlayer(duration: recording.duration, muted: muted))
    }

    private var media: ListeningMedia? { model.item(ListeningMedia.self, id: recording.id) }
    private var revision: UUID? { timeline?.captions.revision }

    var body: some View {
        GeometryReader { area in
            let compact = area.size.width < 740, short = area.size.height < 530
            VStack(alignment: .leading, spacing: short ? 8 : 13) {
                toolbar(compact: compact)
                ListeningControls(recording: recording, media: media, player: player, compact: compact, short: short,
                                  open: open, mark: mark, annotate: { present(.clip(ListeningClip(title: "", span: $0))) },
                                  relink: relink)
                if compact {
                    HStack {
                        Picker("Show", selection: $clipsTab) {
                            Text("Transcript").tag(false)
                            Text("Clips").tag(true)
                        }.pickerStyle(.segmented).labelsHidden()
                        Spacer()
                        if clipsTab { ListeningFilter(recording: recording, openOnly: $openOnly) }
                    }
                }
                HStack(alignment: .top, spacing: 14) {
                    if !compact || !clipsTab { transcript(compact: compact) }
                    if !compact || clipsTab {
                        ListeningClips(recording: recording, openOnly: $openOnly, selection: selection, compact: compact,
                                       select: open, handle: handle, mark: mark)
                            .frame(width: compact ? nil : max(330, area.size.width * 0.405))
                    }
                }
            }
        }
        .onChange(of: model.location, initial: true) { _, route in
            guard route.page == .listening else { player.pause(); return }
            player.reset()
            openOnly = false
            clipsTab = false
            selection = nil
            switch route.section {
            case .listeningClip(let id, _), .listeningOpen(let id):
                guard route.id == recording.id, let clip = recording.clips.first(where: { $0.id == id }) else { return }
                if case .listeningOpen = route.section { openOnly = true }
                open(clip)
            default: break
            }
        }
        .onChange(of: model.modal?.id) { if model.modal != nil { player.pause() } }
        .onChange(of: model.prefs.disabled) { if !model.enabled(.listening) { player.pause() } }
        .onDisappear { player.pause() }
        .task(id: model.revision) { await loadCaptions() }
        .sheet(item: $sheet) { draft in editor(draft) }
        .confirmationDialog((deleting?.title ?? "") + "?", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button(item.title, role: .destructive) { remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.warning) }
        .alert("Rename recording", isPresented: Binding(get: { renaming != nil },
            set: { if !$0 { renaming = nil } }), presenting: renaming) { original in
            TextField("Recording title", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard original == recording else { model.report(DaymarkError("The recording changed. Review it again.")); return }
                var next = original
                next.title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                update(next, message: "Recording renamed")
            }
        }
    }

    private func toolbar(compact: Bool) -> some View {
        ModuleToolbar {
            Menu {
                ForEach(model.items(ListeningRecording.self)) { audio in
                    Button(audio.title, systemImage: audio.id == recording.id ? "checkmark" : "waveform") {
                        model.go(.listening, id: audio.id)
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "waveform").foregroundStyle(.tide)
                    Text(recording.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                }.contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.visible)
                .frame(maxWidth: 338, alignment: .leading)
                .help(recording.title).accessibilityLabel("Choose a recording, " + recording.title)
            Spacer(minLength: 0)
            if timeline?.captions.shared != nil {
                Button(action: sharing) {
                    InfoTag("Shared", symbol: "link", color: .amber)
                }.buttonStyle(.plain).fixedSize().help("Manage caption access for tools")
            }
            if compact {
                Picker("Speed", selection: $player.rate) {
                    ForEach([0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { speed in
                        Text(String(format: "%g×", speed)).tag(speed)
                    }
                }.labelsHidden().frame(width: 72).help("Playback speed")
            }
            Button("Add audio…", systemImage: "plus") { player.pause(); add() }.fixedSize().keyboardShortcut("o")
            Menu {
                Button("Playback shortcuts…", systemImage: "keyboard") { present(.shortcuts) }
                Divider()
                Button("Rename…", systemImage: "pencil") { player.pause(); name = recording.title; renaming = recording }
                Button("Relink audio…", systemImage: "link", action: relink)
                Button(revision == nil ? "Add captions…" : "Replace captions…", systemImage: "captions.bubble", action: captions)
                if revision != nil {
                    Button("Caption access for tools…", systemImage: "lock", action: sharing)
                    Button("Remove captions…", systemImage: "captions.bubble.fill") {
                        player.pause()
                        deleting = Removal(original: recording, captionsOnly: true, revision: revision)
                    }
                }
                Divider()
                Button("Delete recording…", systemImage: "trash", role: .destructive) {
                    player.pause()
                    deleting = Removal(original: recording, media: media, revision: revision)
                }
            } label: { Label("Recording", systemImage: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
        }
    }

    private func transcript(compact: Bool) -> some View {
        ListeningTranscript(timeline: timeline, player: player, compact: compact, chooseCaptions: captions) { cue in
            player.select(cue.span)
            player.play(recording, media: media)
        } quote: { cue in
            present(.clip(ListeningClip(quoting: cue, title: "Quote at " + ListeningSpan.time(cue.start))))
        }.id(revision)
    }

    @ViewBuilder private func editor(_ draft: Draft) -> some View {
        switch draft.mode {
        case .file(let purpose):
            ListeningImport(purpose) { _ in
                if case .captions = purpose { clipsTab = false }
                else { player.relinked() }
            }
        case .shortcuts: ListeningShortcuts()
        case .sharing(let captions, let span):
            ListeningSharing(recording: draft.original, captions: captions, selection: span)
        case .clip(let clip):
            ListeningClipEditor(recording: draft.original, clip: clip, saved: open)
        case .task(let clip):
            ListeningTaskPicker(recording: draft.original, clip: clip)
        case .request(let clip):
            ListeningRequest(recording: draft.original, clip: clip)
        case .source(let clip):
            ListeningQuotePicker(recording: draft.original, clip: clip)
        }
    }

    private func loadCaptions() async {
        do {
            let id = recording.id, db = model.db, previous = loadedCaptionSequence
            let result = try await Task.detached(priority: .userInitiated) { () -> (Int64, ListeningTimeline?) in
                let sequence = try ListeningService(database: db).captionSequence(for: id)
                guard previous != sequence else { return (sequence, nil) }
                return (sequence, try db.get(ListeningCaptions.self, id: id).map(ListeningTimeline.init))
            }.value
            try Task.checkCancellation()
            guard previous != result.0 else { return }
            loadedCaptionSequence = result.0
            timeline = result.1
            if result.1 == nil && !recording.clips.isEmpty { clipsTab = true }
        } catch { if !Task.isCancelled { model.report(error) } }
    }

    private func present(_ mode: Draft.Mode) {
        player.pause()
        sheet = Draft(original: recording, mode: mode)
    }

    private func sharing() {
        guard let timeline else { return }
        present(.sharing(timeline.captions, player.span))
    }

    private func captions() { present(.file(.captions(recording, revision))) }
    private func relink() { present(.file(.relink(recording, media))) }

    private func open(_ clip: ListeningClip) {
        player.pause()
        if clip.reviewed { openOnly = false }
        selection = clip.id
        clipsTab = true
        player.select(clip.span)
    }

    private func mark() {
        let point = ListeningSpan(min(recording.duration - 1, player.position))
        let clip = ListeningClip(title: "Marker at " + ListeningSpan.time(point.start), span: point)
        do {
            if update(try recording.saving(clip), message: "Marked " + point.label) {
                selection = clip.id
                clipsTab = true
            }
        } catch { model.report(error) }
    }

    private func handle(_ action: ListeningAction) {
        do {
            switch action {
            case .edit(let clip): present(.clip(clip))
            case .source(let clip): present(.source(clip))
            case .request(let clip): present(.request(clip))
            case .task(let clip): present(.task(clip))
            case .review(var clip):
                clip.reviewed.toggle()
                update(try recording.saving(clip), message: clip.reviewed ? "Clip reviewed" : "Clip reopened")
            case .unlink(var clip):
                clip.taskID = nil
                update(try recording.saving(clip), message: "Task unlinked")
            case .delete(let clip):
                player.pause()
                deleting = Removal(original: recording, clip: clip)
            }
        } catch { model.report(error) }
    }

    @discardableResult private func update(_ next: ListeningRecording, message: String) -> Bool {
        let previous = recording
        guard model.write({ try ListeningService(database: $0).replace(previous, with: next) }) else { return false }
        model.toast(message) { [weak model] in
            model?.write { try ListeningService(database: $0).replace(next, with: previous) }
        }
        return true
    }

    private func remove(_ item: Removal) {
        let before = item.original
        if let clip = item.clip {
            guard before == recording else { model.report(DaymarkError("The clip changed. Review it again.")); return }
            do {
                let receipt = try ListeningService(database: model.db).remove(clip, from: before)
                model.reload()
                if selection == clip.id { selection = nil }
                model.toast("Clip removed") { [weak model] in
                    model?.write { try ListeningService(database: $0).undo(receipt) }
                }
            } catch { model.report(error) }
        } else if item.captionsOnly {
            if model.write({ try ListeningService(database: $0).changeCaptions(for: before, revision: item.revision, to: nil) }) {
                timeline = nil
            }
        } else if model.write({ try ListeningService(database: $0).delete(before, media: item.media, revision: item.revision) }) {
            model.go(.listening)
        }
    }
}
