import SwiftUI
import DaymarkCore

/// Which clips in the most recently edited recording still need review?
struct ListeningWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var adding = false

    var body: some View {
        let list = model.items(ListeningRecording.self)
        VStack(alignment: .leading, spacing: 10) {
            if let recording = list.first(where: { !$0.open.isEmpty }), let next = recording.open.first {
                HStack(spacing: 6) {
                    Button { model.go(.listening, id: recording.id) } label: {
                        Text(recording.title).font(.headline).lineLimit(1)
                    }.buttonStyle(.plain).help(recording.title)
                    Spacer(minLength: 0)
                    Button { model.go(.listening, id: recording.id, section: .listeningOpen(next.id)) } label: {
                        InfoTag("\(recording.open.count) open", color: .amber)
                    }.fixedSize().buttonStyle(.plain).help("Review open clips in " + recording.title)
                }
                if let media = model.item(ListeningMedia.self, id: recording.id) {
                    Button { model.go(.listening, id: recording.id, section: .listeningClip(next.id)) } label: {
                        let progress = CGFloat(next.span.start) / CGFloat(recording.duration)
                        GeometryReader { frame in
                            ListeningStrip(peaks: media.peaks, progress: progress, compact: true)
                            Rectangle().fill(.ink).frame(width: 1.5).offset(x: frame.size.width * progress)
                        }.contentShape(Rectangle())
                    }.frame(height: 46).buttonStyle(.plain)
                        .accessibilityLabel("Open next clip at " + next.span.label).help(next.title)
                } else {
                    Label("Audio not linked", systemImage: "waveform.slash").font(.callout).foregroundStyle(.mutedInk)
                }
                ForEach(recording.open.prefix(3)) { clip in
                    Button { model.go(.listening, id: recording.id, section: .listeningClip(clip.id)) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: clip.symbol).foregroundStyle(clip.tint).frame(width: 14)
                            Text(ListeningSpan.time(clip.span.start)).monospacedDigit()
                                .font(.callout.weight(.medium)).foregroundStyle(.mutedInk).fixedSize()
                            Text(clip.title).lineLimit(1)
                            Spacer(minLength: 0)
                        }.frame(height: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(clip.title + "  " + clip.span.label)
                }
                Spacer(minLength: 0)
            } else {
                Spacer()
                Label(list.isEmpty ? "Mark a moment" : "No open clips", systemImage: "waveform").font(.headline)
                if let audio = list.first {
                    Button(audio.title) { model.go(.listening, id: audio.id) }.lineLimit(1).help(audio.title)
                } else {
                    Text("Choose local audio to save a clip, a quote or a follow-up.").foregroundStyle(.mutedInk)
                    Button("Add recording…", systemImage: "plus") { adding = true }
                }
                Spacer()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .sheet(isPresented: $adding) { ListeningImport { model.go(.listening, id: $0) } }
    }
}
