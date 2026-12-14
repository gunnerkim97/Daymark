import SwiftUI
import DaymarkCore

struct ListeningTranscript: View {
    let timeline: ListeningTimeline?
    let player: ListeningPlayer
    let compact: Bool
    let chooseCaptions: () -> Void
    let listen: (ListeningCue) -> Void
    let quote: (ListeningCue) -> Void

    @State private var query = ""
    @State private var hits: [ListeningCue] = []
    @State private var pending = false
    @State private var follow = true
    @State private var active = [Int]()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if !compact { Text("Transcript").font(.system(size: 15, weight: .semibold)) }
                if timeline != nil {
                    TextField("Find in captions", text: $query)
                        .textFieldStyle(.roundedBorder).accessibilityLabel("Find in captions")
                        .onSubmit { if !query.isEmpty && !pending, let cue = hits.first { listen(cue) } }
                    if !query.isEmpty { IconButton("Clear search", "xmark.circle.fill") { query = "" } }
                    else {
                        Toggle("Follow", systemImage: "text.line.first.and.arrowtriangle.forward", isOn: $follow)
                            .toggleStyle(.button).fixedSize()
                            .help("Keep the current caption in view")
                    }
                }
            }
            if let timeline { list(timeline) }
            else {
                VStack(spacing: 12) {
                    Spacer(minLength: 0)
                    Text("No captions yet").font(.headline)
                    Text("Mark moments as you listen or add a timed transcript.").foregroundStyle(.mutedInk)
                        .multilineTextAlignment(.center).lineLimit(3).frame(maxWidth: 255)
                    Button("Add captions…", systemImage: "captions.bubble", action: chooseCaptions)
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(padding: compact ? 10 : 14)
    }

    private func displayed(_ timeline: ListeningTimeline) -> [ListeningCue] {
        query.isEmpty ? timeline.captions.cues : hits
    }

    private func list(_ timeline: ListeningTimeline) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if !query.isEmpty && !pending && hits.isEmpty {
                        Text("No matching captions").foregroundStyle(.mutedInk).padding(.top, 8)
                    }
                    ForEach(displayed(timeline)) { cue in
                        let highlighted = active.contains(cue.id)
                        HStack(alignment: .top, spacing: 7) {
                            Button { listen(cue) } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(ListeningSpan.time(cue.start)).monospacedDigit()
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(highlighted ? Color.tide : .mutedInk)
                                        .padding(.top, 2).fixedSize()
                                    Text(verbatim: cue.text).font(.system(size: 14))
                                        .lineSpacing(3).multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }.padding(.vertical, 9).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Listen at " + cue.span.label)
                                .accessibilityLabel("Listen at " + cue.span.label + ", " + cue.text)
                                .accessibilityValue(highlighted ? "Current caption" : "")
                            IconButton("Save this caption as a quote", "quote.opening") { quote(cue) }.padding(.top, 3)
                        }.padding(.horizontal, 8)
                            .background(highlighted ? Color.tide.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(alignment: .leading) {
                                if highlighted { Capsule().fill(.tide).frame(width: 2).padding(.vertical, 7) }
                            }
                            .id(cue.id)
                    }
                }.padding(.trailing, 3)
            }
            .onReceive(player.$position) { ms in
                let next = timeline.active(at: ms)
                guard active != next else { return }
                active = next
                if follow && query.isEmpty, let id = next.first { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: follow) { if follow, let id = active.first { proxy.scrollTo(id, anchor: .center) } }
            .task(id: query) {
                guard !query.isEmpty else {
                    hits = []
                    pending = false
                    if follow, let id = active.first { proxy.scrollTo(id, anchor: .center) }
                    return
                }
                pending = true
                hits = []
                let term = query
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    let job = Task.detached(priority: .userInitiated) { () -> [ListeningCue] in
                        timeline.captions.cues.filter { !Task.isCancelled && $0.text.localizedCaseInsensitiveContains(term) }
                    }
                    let rows = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                    try Task.checkCancellation()
                    hits = rows
                    pending = false
                    if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) }
                } catch { }
            }
        }
    }
}
