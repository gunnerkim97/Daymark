import SwiftUI
import DaymarkCore

struct ListeningRequest: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let recording: ListeningRecording
    let clip: ListeningClip
    @State private var composing = false

    private var current: Bool {
        model.enabled(.agents) && model.enabled(.listening) &&
            model.item(ListeningRecording.self, id: recording.id)?.clips.contains(clip) == true
    }

    var body: some View {
        let draft = try? clip.excerptRequest()
        VStack(alignment: .leading, spacing: 14) {
            Text("Review a quote with an agent").font(.title3.weight(.semibold))
            if let draft, current {
                Text("Only this text goes into the draft. Check it for private details before sending it to a provider.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Text(verbatim: draft.prompt).textSelection(.enabled).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 209).panel(padding: 14)
            } else {
                Text("The clip or available modules changed. Close this sheet and review the current selection.")
                    .foregroundStyle(.coral)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if draft != nil && current {
                    Button("Open in Agents…") { composing = true }.buttonStyle(.borderedProminent)
                }
            }
        }.padding(22).frame(width: 490).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .sheet(isPresented: $composing) {
                if let draft, current { AgentComposer(draft: draft) }
                else { Button("Close") { composing = false }.padding() }
            }
    }
}
