import SwiftUI
import DaymarkCore

struct ProofBriefSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let proof: VisualProof
    @State private var selected: Set<UUID>
    @State private var include = false
    @State private var text: String?
    @State private var message: String?
    @State private var composing = false
    init(proof: VisualProof, selection: UUID? = nil) {
        self.proof = proof
        _selected = State(initialValue: Set(proof.issues.filter { $0.id == selection && $0.state(at: proof.current) != .accepted }.map(\.id)))
    }
    private var valid: Bool { model.enabled(.proofs) && model.item(VisualProof.self, id: proof.id) == proof }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(text == nil ? "Prepare a review request" : "Review the request").font(.title3.weight(.semibold))
                Spacer()
                InfoTag("Text only", symbol: "text.alignleft", color: .tide)
            }
            if !valid {
                Text("The proof has changed. Close this sheet and review the latest revision.").foregroundStyle(.coral)
                Spacer()
            } else if let text {
                Text("Only the text below goes into the draft. Check it for sensitive details before sending it to a provider.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Text(verbatim: text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }.panel(padding: 12)
            } else {
                Text(proof.title).font(.headline).lineLimit(1)
                ProofVariantTags(proof: proof)
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(proof.issues.filter { $0.state(at: proof.current) != .accepted }) { issue in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(get: { selected.contains(issue.id) }, set: { value in
                                    if value { selected.insert(issue.id) } else { selected.remove(issue.id) }
                                })).labelsHidden().toggleStyle(.checkbox).accessibilityLabel(issue.title)
                                    .disabled(selected.count >= 10 && !selected.contains(issue.id))
                                ProofNumber(number: proof.ordinal(issue), state: issue.state(at: proof.current))
                                Text(issue.title).lineLimit(2)
                                Spacer()
                            }
                        }
                    }
                }.panel(padding: 12)
                Toggle("Include the expected results", isOn: $include).toggleStyle(.checkbox)
                Text("Select up to ten issues. The draft includes their titles and coordinates, screen name, language, appearance and revision details. Screenshots, tasks and verdict notes stay out.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if let message { Text(message).foregroundStyle(.coral).font(.callout) }
            HStack {
                if text != nil { Button("Back") { text = nil } }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if valid {
                    if text == nil {
                        Button("Preview request") {
                            do { text = try ProofBrief(proof, selected: selected, includeGuidance: include).prompt(); message = nil }
                            catch { message = error.localizedDescription }
                        }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
                    } else if model.enabled(.agents) {
                        Button("Open in Agents…") { composing = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }.padding(20).frame(width: 525, height: 455).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .sheet(isPresented: $composing) {
                if let text, valid && model.enabled(.agents) { AgentComposer(draft: AgentRequest(prompt: text)) }
                else { Button("Close") { composing = false }.padding(20) }
            }
    }
}
