import SwiftUI
import DaymarkCore

/// One device-local excerpt per recording. The preview, committed interval
/// and tool response all use ListeningCaptions.preview.
struct ListeningSharing: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let recording: ListeningRecording
    let captions: ListeningCaptions
    @State private var start: String
    @State private var end: String
    @State private var issue: String?

    init(recording: ListeningRecording, captions: ListeningCaptions, selection: ListeningSpan) {
        self.recording = recording
        self.captions = captions
        let cue = captions.cues.first { $0.end > selection.start } ?? captions.cues.first
        let initial = captions.shared?.span ?? (selection.end == nil ? cue?.span : selection) ?? selection
        _start = State(initialValue: ListeningSpan.time(initial.start, exact: true))
        _end = State(initialValue: initial.end.map { ListeningSpan.time($0, exact: true) } ?? "")
    }

    var body: some View {
        let preview = Result { () -> (ListeningSpan, [ListeningCue]) in
            let span = try ListeningTimes.parse(start, end, duration: recording.duration)
            return (span, try captions.preview(span, duration: recording.duration))
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Caption access for tools").font(.title3.weight(.semibold))
                Spacer()
                if let shared = captions.shared { InfoTag("Shared " + shared.span.label, symbol: "link", color: .amber) }
                else { InfoTag("Private", symbol: "lock", color: .good) }
            }
            Text(recording.title).font(.headline).lineLimit(1)
            Text("Sharing lets CLI and MCP clients with caption access read the text below until you stop sharing or replace the transcript. Turning off Listening keeps this permission.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            ListeningTimes(start: $start, end: $end, duration: recording.duration)
            if case .success(let (span, cues)) = preview, let end = span.end {
                HStack {
                    InfoTag(ListeningSpan.time(end - span.start, exact: true) + " selected", color: .tide, dense: true)
                    Text(cues.count == 1 ? "1 complete caption" : "\(cues.count) complete captions").font(.callout)
                    Spacer()
                    Text("2 min limit").font(.callout).foregroundStyle(.mutedInk)
                }
            } else {
                Text("Include complete captions within two minutes.").font(.callout).foregroundStyle(.mutedInk)
            }
            ScrollView {
                switch preview {
                case .failure(let failure):
                    Text(failure.localizedDescription).foregroundStyle(.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .success(let result):
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(result.1) { cue in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(cue.span.label).font(.callout).monospacedDigit().foregroundStyle(.tide)
                                Text(verbatim: cue.text).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(height: 153).panel(padding: 12)
            if let issue { Text(issue).foregroundStyle(.coral).lineLimit(2) }
            HStack {
                if captions.shared != nil { Button("Stop sharing") { save(nil) } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(captions.shared == nil ? "Share with tools" : "Replace excerpt") {
                    if case .success(let result) = preview { save(result.0) }
                }.disabled((try? preview.get().0) == nil || (try? preview.get().0) == captions.shared?.span)
            }
        }.padding(21).frame(width: 509).background(.canvas).foregroundStyle(.ink).tint(.brand)
    }

    private func save(_ span: ListeningSpan?) {
        guard model.enabled(.listening) else { return }
        do {
            let updated = try captions.sharing(span, duration: recording.duration)
            try ListeningService(database: model.db).changeCaptions(for: recording, revision: captions.revision, to: updated)
            model.reload()
            dismiss()
            model.toast(span == nil ? "Caption access revoked" : "Selected captions shared with tools")
        } catch { issue = error.localizedDescription }
    }
}
