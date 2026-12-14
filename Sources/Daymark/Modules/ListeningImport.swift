import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct ListeningImport: View {
    enum Purpose {
        case add
        case relink(ListeningRecording, ListeningMedia?)
        case captions(ListeningRecording, UUID?)

        var name: String {
            switch self {
            case .add: "Add recording"
            case .relink: "Relink audio"
            case .captions(_, let old): old == nil ? "Add captions" : "Replace captions"
            }
        }
        var original: ListeningRecording? {
            switch self {
            case .add: nil
            case .relink(let audio, _), .captions(let audio, _): audio
            }
        }
    }

    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let purpose: Purpose
    var saved: (UUID) -> Void
    @State private var title = ""
    @State private var pair: (ListeningRecording, ListeningMedia)?
    @State private var captions: ListeningCaptions?
    @State private var worker: Task<Void, Never>?
    @State private var issue: String?

    init(_ purpose: Purpose = .add, saved: @escaping (UUID) -> Void) {
        self.purpose = purpose
        self.saved = saved
    }

    private var canSave: Bool {
        guard worker == nil else { return false }
        switch purpose {
        case .add: return pair != nil && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .relink: return pair != nil
        case .captions: return captions != nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(purpose.name).font(.title3.weight(.semibold))
                Spacer()
                if worker != nil { ProgressView().controlSize(.small) }
            }
            if let audio = purpose.original {
                Text(audio.title).font(.headline).lineLimit(2)
            }
            if case .captions = purpose {
                captionPicker
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        if let pair {
                            ListeningStrip(peaks: pair.1.peaks, progress: 1).frame(height: 52)
                            Text(ListeningSpan.time(pair.0.duration, exact: true)).monospacedDigit()
                        } else {
                            Image(systemName: "waveform").font(.title).foregroundStyle(.tide)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("WAV, AIFF, M4A, MP3, CAF or FLAC").fontWeight(.medium)
                                Text("Up to 256 MB and six hours").font(.callout).foregroundStyle(.mutedInk)
                            }
                        }
                        Spacer(minLength: 0)
                        Button("Choose audio…", action: chooseAudio).disabled(worker != nil)
                    }.frame(minHeight: 52)
                    if case .add = purpose {
                        TextField("Recording title", text: $title).textFieldStyle(.roundedBorder)
                    }
                }.panel(padding: 14)
                if case .add = purpose { captionPicker }
            }
            if let issue {
                Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            Label(scope, systemImage: "internaldrive").font(.callout).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { worker?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(purpose.name, action: save).buttonStyle(.borderedProminent).disabled(!canSave)
            }
        }.padding(22).frame(width: 526).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onDisappear { worker?.cancel() }
            .onChange(of: title) { issue = nil }
    }

    private var scope: String {
        switch purpose {
        case .add: return "Audio stays in its file. This workspace and full backups store the path, fingerprint, waveform and any captions. Tools can read the title and marker times. Captions start private."
        case .relink: return "Choose an identical local copy. Daymark checks the entire file before updating its path. Your saved clips and captions stay in place."
        case .captions(_, let old): return (old == nil ? "" : "This replaces the current transcript. Saved quotes stay unchanged. ") +
            "Caption text stays in this workspace and full backups. Replacing it stops tool access to the previous excerpt."
        }
    }

    private var captionPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("WebVTT captions").fontWeight(.medium)
                    if let captions {
                        Text("\(captions.cues.count.formatted()) timed cues").font(.callout).foregroundStyle(.tide)
                    } else {
                        Text(purpose.original == nil ? "Optional, up to 2 MB" : "UTF-8, up to 2 MB").font(.callout).foregroundStyle(.mutedInk)
                    }
                }
                Spacer()
                if captions != nil { IconButton("Clear selected captions", "xmark") { captions = nil } }
                Button("Choose .vtt…", action: chooseCaptions)
                    .disabled(worker != nil || (pair == nil && purpose.original == nil))
            }
            if let cue = captions?.cues.first {
                Divider()
                Text(cue.span.label).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                Text(cue.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
        }.panel(padding: 14)
    }

    private func chooseAudio() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ListeningMedia.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Check audio"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        pair = nil
        captions = nil
        issue = nil
        let original = purpose.original
        worker = Task {
            defer { worker = nil }
            let read = Task.detached(priority: .userInitiated) { try ListeningMedia.inspect(file, matching: original) }
            do {
                let result = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
                try Task.checkCancellation()
                title = result.0.title
                pair = result
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    private func chooseCaptions() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "vtt") ?? .plainText]
        panel.prompt = "Check captions"
        guard let audio = purpose.original ?? pair?.0, panel.runModal() == .OK, let file = panel.url else { return }
        captions = nil
        issue = nil
        worker = Task {
            defer { worker = nil }
            let read = Task.detached(priority: .userInitiated) { try ListeningMedia.captions(at: file, for: audio) }
            do {
                let result = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
                try Task.checkCancellation()
                captions = result
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    private func save() {
        guard canSave, var recording = purpose.original ?? pair?.0, model.enabled(.listening) else { return }
        let service = ListeningService(database: model.db)
        do {
            switch purpose {
            case .add:
                guard let pair else { return }
                recording.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                try service.add(recording, media: pair.1, captions: captions)
            case .relink(_, let previous):
                guard let pair else { return }
                try service.relink(recording, previous: previous, to: pair.1)
            case .captions(_, let revision):
                guard let captions else { return }
                try service.changeCaptions(for: recording, revision: revision, to: captions)
            }
            model.reload()
            dismiss()
            saved(recording.id)
        } catch { issue = error.localizedDescription }
    }
}
